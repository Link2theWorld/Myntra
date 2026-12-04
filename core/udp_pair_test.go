package core

import (
	"slices"
	"testing"

	"github.com/metacubex/mihomo/config"
	C "github.com/metacubex/mihomo/constant"
)

type stubNode struct {
	C.Proxy
	name string
	tp   C.AdapterType
	addr string
	udp  bool
}

func (s stubNode) Name() string        { return s.name }
func (s stubNode) Type() C.AdapterType { return s.tp }
func (s stubNode) Addr() string        { return s.addr }
func (s stubNode) SupportUDP() bool    { return s.udp }

var (
	naiveA = stubNode{name: "A naive", tp: C.Naive, addr: "a.example:443"}
	tuicA  = stubNode{name: "A tuic", tp: C.Tuic, addr: "a.example:8443", udp: true}
	hy2A   = stubNode{name: "A hy2", tp: C.Hysteria2, addr: "A.Example.:443", udp: true}
	hy2B   = stubNode{name: "B hy2", tp: C.Hysteria2, addr: "b.example:443", udp: true}
	direct = stubNode{name: "DIRECT", tp: C.Direct, addr: "", udp: true}
)

func TestPairUDPTakesTheHy2NodeOfTheSelectedServer(t *testing.T) {
	carrier, err := pairUDP(naiveA, []C.Proxy{direct, tuicA, hy2B, hy2A, naiveA})

	if err != nil || carrier.Name() != hy2A.name {
		t.Fatalf("pairUDP = %v, %v, want %s", carrier, err, hy2A.name)
	}
}

func TestPairUDPKeepsANodeThatCarriesUDPItself(t *testing.T) {
	if carrier, err := pairUDP(hy2B, []C.Proxy{hy2A}); err != nil || carrier.Name() != hy2B.name {
		t.Fatalf("pairUDP = %v, %v, want the selected %s", carrier, err, hy2B.name)
	}
}

func TestPairUDPRefusesRatherThanLeaving(t *testing.T) {
	for name, selected := range map[string]C.Proxy{
		"no node on the same server": stubNode{name: "C naive", tp: C.Naive, addr: "c.example:443"},
		"nothing selected":           nil,
		"a reject selected":          stubNode{name: "REJECT", tp: C.Reject, udp: true},
	} {
		if carrier, err := pairUDP(selected, []C.Proxy{direct, hy2A, hy2B}); err == nil {
			t.Errorf("%s: UDP went to %s, want a refusal", name, carrier.Name())
		}
	}
}

func TestLockdownFoldsAServersHy2NodeIntoItsNaiveNode(t *testing.T) {
	raw := &config.RawConfig{Proxy: []map[string]any{
		{"name": "A naive", "type": "naive", "server": "a.example"},
		{"name": "A hy2", "type": "hysteria2", "server": "a.example"},
		{"name": "B hy2", "type": "hysteria2", "server": "b.example"},
		{"name": udpCarrierName, "type": udpCarrierType},
	}}

	members, _ := lockdownGroupMapping(raw)["proxies"].([]string)

	if !slices.Equal(members, []string{"A naive", "B hy2"}) {
		t.Errorf("members = %v, want the naive node of A and the only node of B", members)
	}
}

func TestLockdownSendsUDPToItsCarrierBeforeTheGroup(t *testing.T) {
	for _, r := range []routing{routingGlobal, routingChina} {
		rules := lockdownRules(r)
		tail := rules[len(rules)-2:]
		if !slices.Equal(tail, []string{"NETWORK,UDP," + udpCarrierName, "MATCH," + lockdownGroup}) {
			t.Errorf("routing %d ends with %v", r, tail)
		}
	}
	if _, err := parseLockdownRules(routingGlobal); err != nil {
		t.Errorf("global rules: %v", err)
	}
}
