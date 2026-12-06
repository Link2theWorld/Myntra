package core

import (
	"errors"
	"fmt"
	"net/netip"
	"slices"
	"testing"

	"core/killswitch"
)

func TestSetGuardStatusPublishesOnlyAChange(t *testing.T) {
	var published []GuardStatus
	previousPublish, previousStatus := publishGuard, guardStatus
	publishGuard = func(status GuardStatus) { published = append(published, status) }
	t.Cleanup(func() {
		publishGuard = previousPublish
		guardStatus = previousStatus
	})
	guardStatus = GuardStatus{State: guardOff}

	blocked := GuardStatus{State: guardBlocked, Message: "no TUN"}
	for _, status := range []GuardStatus{
		{State: guardProtected},
		{State: guardProtected},
		blocked,
		blocked,
		{State: guardOff},
	} {
		setGuardStatus(status)
	}

	want := []GuardStatus{{State: guardProtected}, blocked, {State: guardOff}}
	if !slices.Equal(published, want) {
		t.Fatalf("published %v, want %v", published, want)
	}
}

func fakeKillSwitch(t *testing.T, openErr error) *[]string {
	var calls []string
	previousOpen, previousReopen, previousRelease, previousInstalled := openKillSwitch, reopenKillSwitch, releaseKillSwitch, killSwitchInstalled
	previousPublish, previousStatus := publishGuard, guardStatus
	previousPaused, previousRunning := guardPaused.Load(), isRunning.Load()
	previousLockdown := lockdownOn.Load()
	setLockdown(true)
	openKillSwitch = func([]netip.Prefix) error {
		calls = append(calls, "open")
		return openErr
	}
	reopenKillSwitch = func([]netip.Prefix) error {
		calls = append(calls, "reopen")
		return nil
	}
	releaseKillSwitch = func() error {
		calls = append(calls, "release")
		return nil
	}
	killSwitchInstalled = func() (bool, error) { return false, nil }
	publishGuard = func(GuardStatus) {}
	t.Cleanup(func() {
		openKillSwitch, reopenKillSwitch, releaseKillSwitch, killSwitchInstalled = previousOpen, previousReopen, previousRelease, previousInstalled
		publishGuard, guardStatus = previousPublish, previousStatus
		guardPaused.Store(previousPaused)
		isRunning.Store(previousRunning)
		setLockdown(previousLockdown)
	})
	guardStatus = GuardStatus{State: guardProtected}
	return &calls
}

func TestUnguardKeepsTheBootBlockUnlessPaused(t *testing.T) {
	for _, test := range []struct {
		name    string
		paused  bool
		openErr error
		want    []string
		state   GuardState
	}{
		{name: "running stops", want: []string{"open"}, state: guardOff},
		{name: "paused", paused: true, want: []string{"release"}, state: guardOff},
		{name: "no boot guard", openErr: fmt.Errorf("%w: read-only", killswitch.ErrNoBootGuard), want: []string{"open"}, state: guardOff},
		{name: "open fails", openErr: errors.New("wfp"), want: []string{"open"}, state: guardBlocked},
	} {
		t.Run(test.name, func(t *testing.T) {
			calls := fakeKillSwitch(t, test.openErr)
			guardPaused.Store(test.paused)
			unguard()
			if !slices.Equal(*calls, test.want) {
				t.Fatalf("calls %v, want %v", *calls, test.want)
			}
			if guardStatus.State != test.state {
				t.Fatalf("state %s, want %s", guardStatus.State, test.state)
			}
		})
	}
}

func TestPauseGuardLiftsAStoppedBlockOnlyWhenPausing(t *testing.T) {
	calls := fakeKillSwitch(t, nil)
	isRunning.Store(false)

	_ = handlePauseGuard(false)
	if len(*calls) != 0 {
		t.Fatalf("resuming touched the block: %v", *calls)
	}
	_ = handlePauseGuard(true)
	if !slices.Equal(*calls, []string{"release"}) {
		t.Fatalf("calls %v, want [release]", *calls)
	}

	*calls = nil
	isRunning.Store(true)
	_ = handlePauseGuard(true)
	if len(*calls) != 0 {
		t.Fatalf("pausing a run touched the block before its stop: %v", *calls)
	}
}

func TestPauseGuardIsRefusedWhileTheBlockHolds(t *testing.T) {
	calls := fakeKillSwitch(t, nil)
	isRunning.Store(false)
	guardPaused.Store(false)
	killSwitchInstalled = func() (bool, error) { return true, nil }

	if err := handlePauseGuard(true); !errors.Is(err, errPauseHeld) {
		t.Fatalf("pausing over a held block = %v, want %v", err, errPauseHeld)
	}
	if guardPaused.Load() || len(*calls) != 0 {
		t.Fatalf("a refused pause took effect: paused %v, calls %v", guardPaused.Load(), *calls)
	}
	if err := handlePauseGuard(false); err != nil {
		t.Fatalf("resuming over a held block = %v", err)
	}
}

func TestLANAllowListRefusesAnythingOffTheLAN(t *testing.T) {
	previous := allowedLAN.Load()
	t.Cleanup(func() { allowedLAN.Store(previous) })
	allowedLAN.Store(nil)

	if err := handleLANAllowList([]string{"192.168.1.10", "1.1.1.1"}); err == nil {
		t.Fatal("a public address was accepted")
	}
	if got := lanAllowList(); len(got) != 0 {
		t.Fatalf("a refused list was stored: %v", got)
	}
	if err := handleLANAllowList([]string{"192.168.1.10"}); err != nil {
		t.Fatal(err)
	}
	if got := lanAllowList(); !slices.Equal(got, []netip.Prefix{netip.MustParsePrefix("192.168.1.10/32")}) {
		t.Fatalf("stored %v", got)
	}
}

func TestAStoppedCoreCarriesANewLANListIntoTheBootBlock(t *testing.T) {
	calls := fakeKillSwitch(t, nil)
	previous := allowedLAN.Load()
	t.Cleanup(func() { allowedLAN.Store(previous) })

	isRunning.Store(false)
	if err := handleLANAllowList([]string{"192.168.1.10"}); err != nil {
		t.Fatal(err)
	}
	if !slices.Equal(*calls, []string{"reopen"}) {
		t.Fatalf("calls = %v, want the stopped core to reopen with the new list", *calls)
	}
}
