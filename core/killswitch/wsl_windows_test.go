package killswitch

import (
	"encoding/base64"
	"os"
	"path/filepath"
	"testing"
	"unicode/utf16"
)

func TestCoverageNeedsAWSLThatHonoursThePolicyOrTheFirewall(t *testing.T) {
	for _, test := range []struct {
		name      string
		version   string
		installed bool
		blocked   bool
		want      string
	}{
		{name: "no WSL", want: WSLCovered},
		{name: "current", version: "2.6.3.0", installed: true, want: WSLCovered},
		{name: "first with the policy", version: "2.5.1.0", installed: true, want: WSLCovered},
		{name: "older, no firewall", version: "2.4.13.0", installed: true, want: WSLOutdated},
		{name: "older behind the firewall", version: "2.4.13.0", installed: true, blocked: true, want: WSLCovered},
		{name: "inbox", installed: true, blocked: true, want: WSLOutdated},
	} {
		t.Run(test.name, func(t *testing.T) {
			if got := coverage(parseVersion(test.version), test.installed, test.blocked); got != test.want {
				t.Fatalf("coverage = %q, want %q", got, test.want)
			}
		})
	}
}

func TestParseVersionTakesThreeNumbers(t *testing.T) {
	for text, want := range map[string][3]int{
		"2.6.3.0":  {2, 6, 3},
		"2.5":      {2, 5, 0},
		"10.0.1.2": {10, 0, 1},
		"":         {},
		"2.x.1":    {},
	} {
		if got := parseVersion(text); got != want {
			t.Errorf("parseVersion(%q) = %v, want %v", text, got, want)
		}
	}
}

func TestPowerShellIgnoresTheCallersModulePath(t *testing.T) {
	modules := t.TempDir()
	module := filepath.Join(modules, "NetSecurity")
	if err := os.Mkdir(module, 0o700); err != nil {
		t.Fatal(err)
	}
	fake := "function Get-NetFirewallHyperVVMCreator { 'hijacked' }\nExport-ModuleMember -Function *"
	if err := os.WriteFile(filepath.Join(module, "NetSecurity.psm1"), []byte(fake), 0o600); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PSModulePath", modules)
	out, err := powershell(`(Get-Command NetSecurity\Get-NetFirewallHyperVVMCreator).Module.ModuleBase`)
	if err != nil {
		t.Fatal(err)
	}
	if filepath.Clean(out) == filepath.Clean(module) {
		t.Fatalf("the cmdlet came from the caller's %s", out)
	}
}

func TestFirewallStateTakesOnlyTheCmdletValues(t *testing.T) {
	if enabled, outbound, err := parseFirewallState("NotConfigured,Allow\r\n"); err != nil || enabled != "NotConfigured" || outbound != "Allow" {
		t.Fatalf("got %q %q %v", enabled, outbound, err)
	}
	for _, state := range []string{"", "True", "True,Block,Allow", "True; Remove-Item C:\\,Block", "True,Block; calc"} {
		if _, _, err := parseFirewallState(state); err == nil {
			t.Errorf("%q accepted", state)
		}
	}
}

func TestPowerShellReturnsTheOutputAlone(t *testing.T) {
	out, err := powershell(`Write-Progress -Activity 'Preparing modules'; Write-Warning 'noise'; 'NotConfigured,Block'`)
	if err != nil {
		t.Fatal(err)
	}
	if out != "NotConfigured,Block" {
		t.Errorf("output = %q, want the value alone", out)
	}
}

func TestPowerShellFailsWhenACmdletFails(t *testing.T) {
	if out, err := powershell(`Get-Item -LiteralPath 'HKLM:\SOFTWARE\Myntra\NoSuchKey'; 'reached'`); err == nil {
		t.Errorf("a failed cmdlet read as success with %q", out)
	}
}

func TestEncodedCommandIsUTF16LittleEndian(t *testing.T) {
	script := `"$($s.Enabled),中"`
	raw, err := base64.StdEncoding.DecodeString(encodeCommand(script))
	if err != nil {
		t.Fatal(err)
	}
	units := make([]uint16, len(raw)/2)
	for i := range units {
		units[i] = uint16(raw[2*i]) | uint16(raw[2*i+1])<<8
	}
	if got := string(utf16.Decode(units)); got != script {
		t.Fatalf("decoded %q, want %q", got, script)
	}
}
