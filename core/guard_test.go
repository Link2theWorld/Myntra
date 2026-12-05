package core

import (
	"slices"
	"testing"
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
