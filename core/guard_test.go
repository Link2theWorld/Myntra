package core

import (
	"errors"
	"fmt"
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
	previousOpen, previousRelease := openKillSwitch, releaseKillSwitch
	previousPublish, previousStatus := publishGuard, guardStatus
	previousPaused, previousRunning := guardPaused.Load(), isRunning.Load()
	previousLockdown := lockdownOn.Load()
	setLockdown(true)
	openKillSwitch = func() error {
		calls = append(calls, "open")
		return openErr
	}
	releaseKillSwitch = func() error {
		calls = append(calls, "release")
		return nil
	}
	publishGuard = func(GuardStatus) {}
	t.Cleanup(func() {
		openKillSwitch, releaseKillSwitch = previousOpen, previousRelease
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
	}{
		{name: "running stops", want: []string{"open"}},
		{name: "paused", paused: true, want: []string{"release"}},
		{name: "no boot guard", openErr: fmt.Errorf("%w: read-only", killswitch.ErrNoBootGuard), want: []string{"open"}},
		{name: "open fails", openErr: errors.New("wfp"), want: []string{"open", "release"}},
	} {
		t.Run(test.name, func(t *testing.T) {
			calls := fakeKillSwitch(t, test.openErr)
			guardPaused.Store(test.paused)
			unguard()
			if !slices.Equal(*calls, test.want) {
				t.Fatalf("calls %v, want %v", *calls, test.want)
			}
			if guardStatus.State != guardOff {
				t.Fatalf("state %s, want off", guardStatus.State)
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
