// Package killswitch blocks whatever would leave the machine outside the TUN.
package killswitch

import (
	"errors"
	"fmt"
	"net"
	"net/netip"
	"sync"
)

var LocalPrefixes = []netip.Prefix{
	netip.MustParsePrefix("10.0.0.0/8"),
	netip.MustParsePrefix("172.16.0.0/12"),
	netip.MustParsePrefix("192.168.0.0/16"),
	netip.MustParsePrefix("169.254.0.0/16"),
	netip.MustParsePrefix("224.0.0.0/4"),
	netip.MustParsePrefix("255.255.255.255/32"),
	netip.MustParsePrefix("fe80::/10"),
	netip.MustParsePrefix("fc00::/7"),
	netip.MustParsePrefix("ff00::/8"),
}

var ErrNoTun = errors.New("killswitch: TUN interface not found")

var ErrNoBootGuard = errors.New("killswitch: the block will not survive a restart")

const (
	released = 0
	noTun    = -1
	opened   = -2
)

var (
	mu      sync.Mutex
	engaged = released
)

// Engage blocks everything but the TUN holding tunAddress, or everything with
// ErrNoTun when there is none. Filters outlive a core that dies, so the machine
// stays blocked until the next core engages or releases.
func Engage(tunAddress netip.Addr) error {
	mu.Lock()
	defer mu.Unlock()
	tun, findErr := interfaceWithAddress(tunAddress)
	key := noTun
	if tun != nil {
		key = tun.Index
	}
	var bootErr error
	if key != engaged {
		bootErr = engage(tun)
		if bootErr != nil && !errors.Is(bootErr, ErrNoBootGuard) {
			return bootErr
		}
		engaged = key
	}
	return errors.Join(findErr, bootErr)
}

// Open lets everything through until a restart, which comes up blocked.
func Open() error {
	mu.Lock()
	defer mu.Unlock()
	err := open()
	if err != nil && !errors.Is(err, ErrNoBootGuard) {
		return err
	}
	engaged = opened
	return err
}

func Release() error {
	mu.Lock()
	defer mu.Unlock()
	if err := release(); err != nil {
		return err
	}
	engaged = released
	return nil
}

func interfaceWithAddress(address netip.Addr) (*net.Interface, error) {
	interfaces, err := net.Interfaces()
	if err != nil {
		return nil, err
	}
	for i := range interfaces {
		addrs, err := interfaces[i].Addrs()
		if err != nil {
			continue
		}
		for _, addr := range addrs {
			prefix, err := netip.ParsePrefix(addr.String())
			if err == nil && prefix.Addr().Unmap() == address {
				return &interfaces[i], nil
			}
		}
	}
	return nil, fmt.Errorf("%w: no interface holds %s", ErrNoTun, address)
}
