package core

import (
	"errors"
	"net/netip"
	"sync"
	"sync/atomic"
	"time"

	"core/killswitch"

	"github.com/metacubex/mihomo/constant/features"
	"github.com/metacubex/mihomo/listener"
	"github.com/metacubex/mihomo/log"
	"github.com/metacubex/mihomo/tunnel"
)

type GuardState string

const (
	guardOff       GuardState = "off"
	guardProtected GuardState = "protected"
	guardBlocked   GuardState = "blocked"
	guardExposed   GuardState = "exposed"
)

type GuardStatus struct {
	State       GuardState `json:"state"`
	Message     string     `json:"message,omitempty"`
	UDP         string     `json:"udp,omitempty"`
	Paused      bool       `json:"paused,omitempty"`
	WSL         string     `json:"wsl,omitempty"`
	WSLPinnedAt int64      `json:"wslPinnedAt,omitempty"`
}

var errPauseHeld = errors.New("the block is still in place: pausing takes the administrator's release first")

const (
	tunAddressWait  = 2 * time.Second
	tunAddressRetry = 100 * time.Millisecond
)

var (
	guardMu     sync.Mutex
	guardStatus = GuardStatus{State: guardOff}
	guardPaused atomic.Bool
	allowedLAN  atomic.Pointer[[]netip.Prefix]

	publishGuard = func(status GuardStatus) {
		sendMessage(GuardMessage, status)
	}
	openKillSwitch      = killswitch.Open
	reopenKillSwitch    = killswitch.Reopen
	releaseKillSwitch   = killswitch.Release
	killSwitchInstalled = killswitch.Installed
)

func setGuardStatus(status GuardStatus) {
	guardMu.Lock()
	changed := status != guardStatus
	guardStatus = status
	guardMu.Unlock()
	if changed {
		publishGuard(status)
	}
}

func handleGuardStatus() GuardStatus {
	guardMu.Lock()
	status := guardStatus
	guardMu.Unlock()
	if status.State != guardOff {
		status.UDP = udpCarrierFor()
	}
	status.Paused = guardPaused.Load()
	wsl := killswitch.WSL()
	status.WSL = wsl.Coverage
	if !wsl.PinnedAt.IsZero() {
		status.WSLPinnedAt = wsl.PinnedAt.Unix()
	}
	return status
}

func guardEnabled() bool {
	return !features.Android && lockdownOn.Load()
}

// A TUN that failed or has not shown its address yet still engages the kill
// switch, so the gap blocks rather than leaks.
func guard() {
	if !guardEnabled() {
		return
	}
	tun := listener.GetTunConf()
	var address netip.Addr
	if tun.Enable && len(tun.Inet4Address) > 0 {
		address = tun.Inet4Address[0].Addr()
	}
	lan := lanAllowList()
	err := killswitch.Engage(address, lan)
	for deadline := time.Now().Add(tunAddressWait); errors.Is(err, killswitch.ErrNoTun) && address.IsValid() && time.Now().Before(deadline); {
		time.Sleep(tunAddressRetry)
		err = killswitch.Engage(address, lan)
	}
	switch {
	case err == nil:
		setGuardStatus(GuardStatus{State: guardProtected})
	case killswitch.Partial(err):
		log.Warnln("[Guard] %s", err)
		setGuardStatus(GuardStatus{State: guardProtected})
	case errors.Is(err, killswitch.ErrNoTun):
		log.Errorln("[Guard] TUN is down, all traffic is blocked: %s", err)
		setGuardStatus(GuardStatus{State: guardBlocked, Message: err.Error()})
	default:
		log.Errorln("[Guard] kill switch failed, traffic can leave outside the TUN: %s", err)
		setGuardStatus(GuardStatus{State: guardExposed, Message: err.Error()})
	}
}

// Only a deliberate stop opens and only a paused one releases: a core that dies
// stays blocking.
func unguard() {
	if !guardEnabled() {
		return
	}
	if guardPaused.Load() {
		if err := releaseKillSwitch(); err != nil {
			log.Errorln("[Guard] release kill switch: %s", err)
			setGuardStatus(GuardStatus{State: guardBlocked, Message: err.Error()})
			return
		}
		setGuardStatus(GuardStatus{State: guardOff})
		return
	}
	err := openKillSwitch(lanAllowList())
	if err != nil && !killswitch.Partial(err) {
		log.Errorln("[Guard] open kill switch: %s", err)
		setGuardStatus(GuardStatus{State: guardBlocked, Message: err.Error()})
		return
	}
	if err != nil {
		log.Warnln("[Guard] %s", err)
	}
	setGuardStatus(GuardStatus{State: guardOff})
}

// The app keeps the pause where the user can write, so a held block refuses it.
func handlePauseGuard(paused bool) error {
	configMu.Lock()
	defer configMu.Unlock()
	if paused && guardEnabled() {
		held, err := killSwitchInstalled()
		if err != nil {
			return err
		}
		if held {
			return errPauseHeld
		}
	}
	guardPaused.Store(paused)
	// Opening on resume would leak between a boot and the run that follows.
	if paused && !isRunning.Load() {
		unguard()
	}
	return nil
}

func lanAllowList() []netip.Prefix {
	if lan := allowedLAN.Load(); lan != nil {
		return *lan
	}
	return nil
}

func handleLANAllowList(entries []string) error {
	lan, err := killswitch.ParseLAN(entries)
	if err != nil {
		return err
	}
	configMu.Lock()
	defer configMu.Unlock()
	allowedLAN.Store(&lan)
	if lockdownOn.Load() && currentConfig != nil {
		rules, err := parseLockdownRules(routing(currentRouting.Load()))
		if err != nil {
			return err
		}
		tunnel.UpdateRules(rules, nil, tunnel.RuleProviders())
	}
	if isRunning.Load() {
		killswitch.Forget()
		guard()
		return nil
	}
	if !guardEnabled() {
		return nil
	}
	if err := reopenKillSwitch(lan); err != nil {
		if !killswitch.Partial(err) {
			return err
		}
		log.Warnln("[Guard] %s", err)
	}
	return nil
}
