package killswitch

import (
	"net/netip"
	"slices"
	"testing"
	"time"
)

func TestAnAllowanceOpensOnlyBriefly(t *testing.T) {
	now := time.Unix(1_800_000_000, 0)
	for offset, want := range map[time.Duration]bool{
		0:                                true,
		-allowanceLifetime:               true,
		-allowanceLifetime - time.Second: false,
		allowanceSkew:                    true,
		allowanceSkew + time.Second:      false,
	} {
		if got := allowanceFresh(now.Add(offset), now); got != want {
			t.Errorf("allowance written %v from now: fresh %v, want %v", offset, got, want)
		}
	}
}

func TestStrictModeTakesOnlyLANInsideWhatItWasTurnedOnWith(t *testing.T) {
	allowed := []netip.Prefix{netip.MustParsePrefix("192.168.1.0/24"), netip.MustParsePrefix("fe80::/10")}
	entries := []netip.Prefix{
		netip.MustParsePrefix("192.168.1.10/32"),
		netip.MustParsePrefix("192.168.0.0/16"),
		netip.MustParsePrefix("10.0.0.1/32"),
		netip.MustParsePrefix("fe80::1/128"),
	}
	within, beyond := WithinStrict(entries, allowed)
	if want := []netip.Prefix{entries[0], entries[3]}; !slices.Equal(within, want) {
		t.Fatalf("within %v, want %v", within, want)
	}
	if want := []netip.Prefix{entries[1], entries[2]}; !slices.Equal(beyond, want) {
		t.Fatalf("beyond %v, want %v", beyond, want)
	}
}

func TestAStrictLANThatCannotBeReadAllowsNone(t *testing.T) {
	if lan, err := parseStrictLAN([]string{"192.168.1.0/24", "8.8.8.8/32"}); lan != nil || err == nil {
		t.Fatalf("a public address in the record gave %v, %v", lan, err)
	}
	if lan, err := parseStrictLAN([]string{"192.168.1.0/24", "nonsense"}); lan != nil || err == nil {
		t.Fatalf("an unreadable line gave %v, %v", lan, err)
	}
}
