package killswitch

import (
	"context"
	"encoding/base64"
	"encoding/binary"
	"errors"
	"fmt"
	"os/exec"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"syscall"
	"time"
	"unicode/utf16"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"
)

type wslPolicy struct {
	name  string
	value uint32
}

// WSL 2 in NAT or mirrored mode leaves through the physical adapter without
// meeting a filter here. VirtioProxy (4) opens the guest's connections from a
// host process the filters govern, and these policies outrank .wslconfig.
var wslPolicies = []wslPolicy{
	{"AllowNetworkingModeUserSetting", 0},
	{"DefaultNetworkingMode", 4},
	{"AllowFirewallUserSetting", 0},
}

// WSL containers pick their own networking, NAT included, whatever the policies
// above say, so they are turned off wherever the Hyper-V firewall cannot hold a
// NAT guest back.
var containerPolicy = wslPolicy{"AllowWSLContainer", 0}

const (
	wslPolicyKey = `SOFTWARE\Policies\WSL`
	backupParent = `SOFTWARE\Myntra`
	wslBackupKey = backupParent + `\WSLGuard`
	wslMSIKey    = `SOFTWARE\Microsoft\Windows\CurrentVersion\Lxss\MSI`
	mpssvcKey    = `SYSTEM\CurrentControlSet\Services\MpsSvc\Parameters`
	wslCreator   = "{40E0AC32-46A5-438A-A0B2-2B479E8F2E90}"

	policiesSaved    = "PoliciesSaved"
	pinnedAt         = "PinnedAt"
	containersOff    = "ContainersOff"
	firewallOriginal = "FirewallOriginal"
	firewallBlocked  = "FirewallBlocked"

	hyperVFirewallBuild = 22621
)

var (
	// The first WSL that takes DefaultNetworkingMode from policy, and the first
	// that puts its NAT guests behind the Hyper-V firewall.
	policyWSL   = [3]int{2, 5, 1}
	firewallWSL = [3]int{2, 0, 0}

	// A firewall that cannot hold NAT guests back will not start to, so one Core asks once.
	firewallTried bool
)

func guardWSL() error {
	wsl = WSLState{}
	backup, _, err := registry.CreateKey(registry.LOCAL_MACHINE, wslBackupKey, registry.QUERY_VALUE|registry.SET_VALUE)
	if err != nil {
		return fmt.Errorf("%w: %v", ErrNoWSLGuard, err)
	}
	defer backup.Close()
	policy, _, err := registry.CreateKey(registry.LOCAL_MACHINE, wslPolicyKey, registry.QUERY_VALUE|registry.SET_VALUE)
	if err != nil {
		return fmt.Errorf("%w: %v", ErrNoWSLGuard, err)
	}
	defer policy.Close()
	if err := savePolicies(backup, policy); err != nil {
		return fmt.Errorf("%w: %v", ErrNoWSLGuard, err)
	}
	changed, err := pin(policy, wslPolicies...)
	if err != nil {
		return fmt.Errorf("%w: %v", ErrNoWSLGuard, err)
	}
	if changed {
		if err := backup.SetQWordValue(pinnedAt, uint64(time.Now().Unix())); err != nil {
			return fmt.Errorf("%w: %v", ErrNoWSLGuard, err)
		}
	}

	var firewallErr error
	if !hasValue(backup, firewallBlocked) && !firewallTried {
		firewallTried = true
		firewallErr = blockWSLNAT(backup)
	}
	blocked := hasValue(backup, firewallBlocked)
	if blocked {
		err = liftContainerBan(policy, backup)
	} else {
		err = banContainers(policy, backup)
	}
	if err != nil {
		return fmt.Errorf("%w: %v", ErrNoWSLGuard, err)
	}
	version, installed := wslVersion()
	wsl = WSLState{Coverage: coverage(version, installed, blocked), PinnedAt: pinTime(backup)}
	return firewallErr
}

func savePolicies(backup, policy registry.Key) error {
	if hasValue(backup, policiesSaved) {
		return nil
	}
	for _, p := range append(slices.Clone(wslPolicies), containerPolicy) {
		if value, kind, err := policy.GetIntegerValue(p.name); err == nil && kind == registry.DWORD {
			if err := backup.SetDWordValue(p.name, uint32(value)); err != nil {
				return err
			}
		}
	}
	return backup.SetDWordValue(policiesSaved, 1)
}

// WSL reads its policies as DWORDs only, so any other type is rewritten.
func pin(policy registry.Key, policies ...wslPolicy) (changed bool, err error) {
	for _, p := range policies {
		if value, kind, err := policy.GetIntegerValue(p.name); err == nil && kind == registry.DWORD && value == uint64(p.value) {
			continue
		}
		if err := policy.SetDWordValue(p.name, p.value); err != nil {
			return changed, err
		}
		changed = true
	}
	return changed, nil
}

func banContainers(policy, backup registry.Key) error {
	changed, err := pin(policy, containerPolicy)
	if err != nil || !changed {
		return err
	}
	return backup.SetDWordValue(containersOff, 1)
}

// Only a ban this guard wrote is lifted, so one an administrator set stays.
func liftContainerBan(policy, backup registry.Key) error {
	if !hasValue(backup, containersOff) {
		return nil
	}
	if err := restore(policy, backup, containerPolicy); err != nil {
		return err
	}
	return backup.DeleteValue(containersOff)
}

// A value someone changed since the guard wrote it is theirs, so it stays.
func restore(policy, backup registry.Key, p wslPolicy) error {
	if value, kind, err := policy.GetIntegerValue(p.name); err != nil || kind != registry.DWORD || value != uint64(p.value) {
		return nil
	}
	if value, _, err := backup.GetIntegerValue(p.name); err == nil {
		return policy.SetDWordValue(p.name, uint32(value))
	}
	if err := policy.DeleteValue(p.name); err != nil && !errors.Is(err, registry.ErrNotExist) {
		return err
	}
	return nil
}

func pinTime(backup registry.Key) time.Time {
	seconds, _, err := backup.GetIntegerValue(pinnedAt)
	if err != nil {
		return time.Time{}
	}
	at := time.Unix(int64(seconds), 0)
	if at.Before(time.Now().Add(-windows.DurationSinceBoot())) {
		return time.Time{}
	}
	return at
}

// The Store WSL's MSI records its version; the inbox WSL and the first Store
// builds, older than the policies and the Hyper-V firewall, record none.
func wslVersion() (version [3]int, installed bool) {
	if key, err := registry.OpenKey(registry.LOCAL_MACHINE, wslMSIKey, registry.QUERY_VALUE); err == nil {
		defer key.Close()
		if text, _, err := key.GetStringValue("Version"); err == nil {
			return parseVersion(text), true
		}
		return [3]int{}, true
	}
	for _, service := range []string{"WSLService", "LxssManager"} {
		if key, err := registry.OpenKey(registry.LOCAL_MACHINE, `SYSTEM\CurrentControlSet\Services\`+service, registry.QUERY_VALUE); err == nil {
			key.Close()
			return [3]int{}, true
		}
	}
	return [3]int{}, false
}

func parseVersion(text string) [3]int {
	var version [3]int
	for i, part := range strings.SplitN(strings.TrimSpace(text), ".", 4) {
		if i == len(version) {
			break
		}
		number, err := strconv.Atoi(part)
		if err != nil {
			return [3]int{}
		}
		version[i] = number
	}
	return version
}

func atLeast(version, minimum [3]int) bool {
	return slices.Compare(version[:], minimum[:]) >= 0
}

func coverage(version [3]int, installed, blocked bool) string {
	if !installed || atLeast(version, policyWSL) || blocked && atLeast(version, firewallWSL) {
		return WSLCovered
	}
	return WSLOutdated
}

// A guest that still comes up in NAT, from a WSL container or a WSL too old for
// the policies, finds the Hyper-V firewall closed. WSL registers its creator
// only when it first starts a NAT or mirrored guest, so the guard does it first.
func blockWSLNAT(backup registry.Key) error {
	if reason := firewallMissing(); reason != "" {
		return fmt.Errorf("%w: %s", ErrNoWSLFirewall, reason)
	}
	if !hasValue(backup, firewallOriginal) {
		state, err := powershell(registerCreator)
		if err != nil {
			return fmt.Errorf("%w: %v", ErrNoWSLFirewall, err)
		}
		if state == "no-v2" {
			return fmt.Errorf("%w: this Windows has only the first Hyper-V firewall, which skips NAT guests", ErrNoWSLFirewall)
		}
		if _, _, err := parseFirewallState(state); err != nil {
			return fmt.Errorf("%w: %v", ErrNoWSLFirewall, err)
		}
		if err := backup.SetStringValue(firewallOriginal, state); err != nil {
			return fmt.Errorf("%w: %v", ErrNoWSLFirewall, err)
		}
	}
	active, err := powershell(blockCreator)
	if err != nil {
		return fmt.Errorf("%w: %v", ErrNoWSLFirewall, err)
	}
	if active != "True,Block" {
		return fmt.Errorf("%w: the setting in effect stays %q", ErrNoWSLFirewall, active)
	}
	if err := backup.SetDWordValue(firewallBlocked, 1); err != nil {
		return fmt.Errorf("%w: %v", ErrNoWSLFirewall, err)
	}
	return nil
}

func firewallMissing() string {
	if build := windows.RtlGetVersion().BuildNumber; build < hyperVFirewallBuild {
		return fmt.Sprintf("Windows build %d has no Hyper-V firewall", build)
	}
	if key, err := registry.OpenKey(registry.LOCAL_MACHINE, mpssvcKey, registry.QUERY_VALUE); err == nil {
		defer key.Close()
		if value, _, err := key.GetIntegerValue("HyperVFirewallDisable"); err == nil && value == 1 {
			return "the Hyper-V firewall is turned off"
		}
	}
	return ""
}

var (
	registerCreator = fmt.Sprintf(`$id = '%s'
try { $null = CimCmdlets\Get-CimInstance -Namespace root/standardcimv2 -ClassName MSFT_NetFirewallHyperVProfile } catch { 'no-v2'; return }
try { $null = NetSecurity\Get-NetFirewallHyperVVMCreator -VMCreatorId $id }
catch {
	try { $null = CimCmdlets\Invoke-CimMethod -Namespace root/standardcimv2 -ClassName MSFT_NetFirewallHyperVVMCreator -MethodName RegisterHyperVVMCreator -Arguments @{ VMCreatorId = $id; FriendlyName = 'WSL' } } catch {}
}
$s = NetSecurity\Get-NetFirewallHyperVVMSetting -PolicyStore PersistentStore -Name $id
"$($s.Enabled),$($s.DefaultOutboundAction)"`, wslCreator)

	blockCreator = fmt.Sprintf(`$id = '%s'
NetSecurity\Set-NetFirewallHyperVVMSetting -PolicyStore PersistentStore -Name $id -Enabled True -DefaultOutboundAction Block
$s = NetSecurity\Get-NetFirewallHyperVVMSetting -PolicyStore ActiveStore -Name $id
"$($s.Enabled),$($s.DefaultOutboundAction)"`, wslCreator)
)

func restoreCreator(enabled, outbound string) string {
	return fmt.Sprintf(`$id = '%s'
$s = NetSecurity\Get-NetFirewallHyperVVMSetting -PolicyStore PersistentStore -Name $id
if ("$($s.Enabled),$($s.DefaultOutboundAction)" -eq 'True,Block') {
	NetSecurity\Set-NetFirewallHyperVVMSetting -PolicyStore PersistentStore -Name $id -Enabled %s -DefaultOutboundAction %s
}`, wslCreator, enabled, outbound)
}

func removeWSLGuard() error {
	backup, err := registry.OpenKey(registry.LOCAL_MACHINE, wslBackupKey, registry.QUERY_VALUE)
	if errors.Is(err, registry.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	var errs []error
	if original, _, err := backup.GetStringValue(firewallOriginal); err == nil {
		if enabled, outbound, err := parseFirewallState(original); err != nil {
			errs = append(errs, err)
		} else if _, err := powershell(restoreCreator(enabled, outbound)); err != nil {
			errs = append(errs, err)
		}
	}
	if hasValue(backup, policiesSaved) {
		errs = append(errs, restoreWSLPolicies(backup))
	}
	backup.Close()
	if err := errors.Join(errs...); err != nil {
		return err
	}
	if err := registry.DeleteKey(registry.LOCAL_MACHINE, wslBackupKey); err != nil {
		return err
	}
	return deleteIfEmpty(backupParent)
}

func restoreWSLPolicies(backup registry.Key) error {
	policy, err := registry.OpenKey(registry.LOCAL_MACHINE, wslPolicyKey, registry.QUERY_VALUE|registry.SET_VALUE)
	if errors.Is(err, registry.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	policies := slices.Clone(wslPolicies)
	if hasValue(backup, containersOff) {
		policies = append(policies, containerPolicy)
	}
	for _, p := range policies {
		if err := restore(policy, backup, p); err != nil {
			policy.Close()
			return err
		}
	}
	policy.Close()
	return deleteIfEmpty(wslPolicyKey)
}

func deleteIfEmpty(path string) error {
	key, err := registry.OpenKey(registry.LOCAL_MACHINE, path, registry.QUERY_VALUE|registry.ENUMERATE_SUB_KEYS)
	if errors.Is(err, registry.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	info, err := key.Stat()
	key.Close()
	if err != nil || info.ValueCount > 0 || info.SubKeyCount > 0 {
		return err
	}
	return registry.DeleteKey(registry.LOCAL_MACHINE, path)
}

func hasValue(key registry.Key, name string) bool {
	_, _, err := key.GetValue(name, nil)
	return err == nil
}

func parseFirewallState(state string) (enabled, outbound string, err error) {
	enabled, outbound, ok := strings.Cut(strings.TrimSpace(state), ",")
	if !ok || !slices.Contains([]string{"True", "False", "NotConfigured"}, enabled) ||
		!slices.Contains([]string{"Allow", "Block", "NotConfigured"}, outbound) {
		return "", "", fmt.Errorf("unexpected Hyper-V firewall state %q", state)
	}
	return enabled, outbound, nil
}

// Redirected, PowerShell writes progress and other streams to stderr as CLIXML.
// It gets none of the caller's environment, which under an elevated uninstaller
// is the user's and could point it at modules the user wrote.
func powershell(script string) (string, error) {
	system, err := windows.GetSystemDirectory()
	if err != nil {
		return "", err
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Minute)
	defer cancel()
	cmd := exec.CommandContext(ctx, filepath.Join(system, "WindowsPowerShell", "v1.0", "powershell.exe"),
		"-NoProfile", "-NonInteractive", "-EncodedCommand",
		encodeCommand("$ProgressPreference = 'SilentlyContinue'; $ErrorActionPreference = 'Stop'; "+script))
	root := filepath.Dir(system)
	cmd.Env = []string{
		"SystemRoot=" + root,
		"windir=" + root,
		"PSModulePath=" + filepath.Join(system, "WindowsPowerShell", "v1.0", "Modules"),
	}
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: windows.CREATE_NO_WINDOW}
	var stderr strings.Builder
	cmd.Stderr = &stderr
	out, err := cmd.Output()
	if err != nil {
		return "", fmt.Errorf("%v: %s", err, strings.TrimSpace(stderr.String()))
	}
	return strings.TrimSpace(string(out)), nil
}

func encodeCommand(script string) string {
	units := utf16.Encode([]rune(script))
	raw := make([]byte, 2*len(units))
	for i, unit := range units {
		binary.LittleEndian.PutUint16(raw[2*i:], unit)
	}
	return base64.StdEncoding.EncodeToString(raw)
}
