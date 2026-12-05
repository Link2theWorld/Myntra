package core

import (
	"errors"
	"net/netip"
	"sync"
	"time"

	"core/killswitch"

	"github.com/metacubex/mihomo/constant/features"
	"github.com/metacubex/mihomo/listener"
	"github.com/metacubex/mihomo/log"
)

type GuardState string

const (
	guardOff       GuardState = "off"
	guardProtected GuardState = "protected"
	guardBlocked   GuardState = "blocked"
	guardExposed   GuardState = "exposed"
)

type GuardStatus struct {
	State   GuardState `json:"state"`
	Message string     `json:"message,omitempty"`
	UDP     string     `json:"udp,omitempty"`
}

const (
	tunAddressWait  = 2 * time.Second
	tunAddressRetry = 100 * time.Millisecond
)

var (
	guardMu     sync.Mutex
	guardStatus = GuardStatus{State: guardOff}

	publishGuard = func(status GuardStatus) {
		sendMessage(GuardMessage, status)
	}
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
	err := killswitch.Engage(address)
	for deadline := time.Now().Add(tunAddressWait); errors.Is(err, killswitch.ErrNoTun) && address.IsValid() && time.Now().Before(deadline); {
		time.Sleep(tunAddressRetry)
		err = killswitch.Engage(address)
	}
	switch {
	case err == nil:
		setGuardStatus(GuardStatus{State: guardProtected})
	case errors.Is(err, killswitch.ErrNoTun):
		log.Errorln("[Guard] TUN is down, all traffic is blocked: %s", err)
		setGuardStatus(GuardStatus{State: guardBlocked, Message: err.Error()})
	default:
		log.Errorln("[Guard] kill switch failed, traffic can leave outside the TUN: %s", err)
		setGuardStatus(GuardStatus{State: guardExposed, Message: err.Error()})
	}
}

// Only a deliberate listener stop releases: a core that dies stays blocking.
func unguard() {
	if !guardEnabled() {
		return
	}
	if err := killswitch.Release(); err != nil {
		log.Errorln("[Guard] release kill switch: %s", err)
		setGuardStatus(GuardStatus{State: guardBlocked, Message: err.Error()})
		return
	}
	setGuardStatus(GuardStatus{State: guardOff})
}
