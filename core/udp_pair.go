package core

import (
	"context"
	"errors"
	"fmt"
	"net"
	"slices"
	"strings"

	"github.com/metacubex/mihomo/adapter/outbound"
	C "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel"
)

// The UDP the selected server cannot carry itself leaves through another node
// on the same server, so both share one exit IP; with none, UDP is refused.
const (
	udpCarrierName = "Myntra UDP"
	udpCarrierType = "myntra-udp"
)

var (
	errUDPOnly      = errors.New("myntra udp carries UDP only")
	errNoSelection  = errors.New("no server is selected")
	udpCarrierRanks = map[C.AdapterType]int{C.Hysteria2: 0, C.Tuic: 1, C.Hysteria: 2}
	notCarriers     = []C.AdapterType{
		C.Direct, C.Reject, C.RejectDrop, C.Compatible, C.Pass, C.Dns, C.Rematch,
		C.Relay, C.Selector, C.Fallback, C.URLTest, C.LoadBalance, C.Pair,
	}
)

type udpCarrier struct {
	*outbound.Base
}

func init() {
	outbound.RegisterExternal(udpCarrierType, func(map[string]any, outbound.BasicOption) (outbound.ProxyAdapter, error) {
		return &udpCarrier{Base: outbound.NewBase(outbound.BaseOption{
			Name: udpCarrierName,
			Type: C.Pair,
			UDP:  true,
		})}, nil
	})
}

func (u *udpCarrier) DialContext(context.Context, *C.Metadata) (C.Conn, error) {
	return nil, errUDPOnly
}

func (u *udpCarrier) ListenPacketContext(ctx context.Context, metadata *C.Metadata) (C.PacketConn, error) {
	carrier, err := currentUDPCarrier()
	if err != nil {
		return nil, err
	}
	pc, err := carrier.ListenPacketContext(ctx, metadata)
	if err != nil {
		return nil, err
	}
	pc.AppendToChains(u)
	return pc, nil
}

func currentUDPCarrier() (C.Proxy, error) {
	proxies := tunnel.Proxies()
	group, ok := proxies[lockdownGroup]
	if !ok {
		return nil, errNoSelection
	}
	selector, ok := group.Adapter().(interface {
		Now() string
		Proxies() []C.Proxy
	})
	if !ok {
		return nil, errNoSelection
	}
	members := selector.Proxies()
	var selected C.Proxy
	for _, member := range members {
		if member.Name() == selector.Now() {
			selected = member
		}
	}
	candidates := members
	for _, proxy := range proxies {
		candidates = append(candidates, proxy)
	}
	return pairUDP(selected, candidates)
}

func pairUDP(selected C.Proxy, candidates []C.Proxy) (C.Proxy, error) {
	if selected == nil || slices.Contains(notCarriers, selected.Type()) {
		return nil, errNoSelection
	}
	if selected.SupportUDP() {
		return selected, nil
	}
	host := serverHost(selected.Addr())
	var best C.Proxy
	for _, candidate := range candidates {
		if !candidate.SupportUDP() || slices.Contains(notCarriers, candidate.Type()) ||
			serverHost(candidate.Addr()) != host {
			continue
		}
		if best == nil || rankCarrier(candidate) < rankCarrier(best) ||
			rankCarrier(candidate) == rankCarrier(best) && candidate.Name() < best.Name() {
			best = candidate
		}
	}
	if best == nil {
		return nil, fmt.Errorf("no UDP node such as hy2 shares the server %s", host)
	}
	return best, nil
}

func rankCarrier(proxy C.Proxy) int {
	if rank, ok := udpCarrierRanks[proxy.Type()]; ok {
		return rank
	}
	return len(udpCarrierRanks)
}

func serverHost(addr string) string {
	host, _, err := net.SplitHostPort(addr)
	if err != nil {
		host = addr
	}
	return strings.TrimSuffix(strings.ToLower(host), ".")
}

func udpCarrierFor() string {
	carrier, err := currentUDPCarrier()
	if err != nil {
		return ""
	}
	return carrier.Name()
}
