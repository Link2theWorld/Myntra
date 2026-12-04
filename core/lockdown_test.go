package core

import (
	"net/netip"
	"os"
	"path/filepath"
	"slices"
	"testing"

	"github.com/metacubex/mihomo/config"
	C "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel"
)

func withLockdown(t *testing.T) {
	t.Helper()
	setLockdown(true)
	t.Cleanup(func() { setLockdown(false) })
}

const leakyProfile = `
mode: global
ipv6: true
external-controller: 127.0.0.1:9090
listeners:
  - {name: back-door, type: mixed, port: 17890}
proxies:
  - {name: node-a, type: socks5, server: 192.0.2.1, port: 1080}
  - {name: escape, type: direct}
proxy-groups:
  - {name: Myntra, type: select, proxies: [DIRECT]}
rules:
  - MATCH,DIRECT
dns:
  enable: true
  enhanced-mode: redir-host
  nameserver: [system://]
tun:
  enable: false
  strict-route: false
  route-exclude-address: [192.168.0.0/16, 8.8.8.0/24]
  exclude-interface: [Ethernet]
`

func loadLockedProfile(t *testing.T, profile string) *config.Config {
	t.Helper()
	path := filepath.Join(t.TempDir(), "config.yaml")
	if err := os.WriteFile(path, []byte(profile), 0o600); err != nil {
		t.Fatalf("write config: %v", err)
	}
	cfg, err := loadConfig(path)
	if err != nil {
		t.Fatalf("loadConfig = %v", err)
	}
	return cfg
}

func TestLockdownReplacesEverythingButTheNodes(t *testing.T) {
	withLockdown(t)

	cfg := loadLockedProfile(t, leakyProfile)

	if cfg.General.Mode != tunnel.Rule {
		t.Errorf("mode = %v, want rule", cfg.General.Mode)
	}
	if cfg.Controller.ExternalController != "" {
		t.Errorf("external controller = %q, want closed", cfg.Controller.ExternalController)
	}
	if len(cfg.Listeners) != 0 {
		t.Errorf("listeners = %v, want none", cfg.Listeners)
	}
	last := cfg.Rules[len(cfg.Rules)-1]
	if last.RuleType() != C.MATCH || last.Adapter() != lockdownGroup {
		t.Errorf("last rule = %s,%s, want MATCH,%s", last.RuleType(), last.Adapter(), lockdownGroup)
	}
	for _, rule := range cfg.Rules {
		if rule.RuleType() == C.GEOSITE {
			t.Errorf("global routing carries %s,%s", rule.RuleType(), rule.Payload())
		}
	}
	if cfg.General.IPv6 || cfg.DNS.IPv6 {
		t.Errorf("ipv6 = %v, dns ipv6 = %v, want both off", cfg.General.IPv6, cfg.DNS.IPv6)
	}
	if cfg.DNS.EnhancedMode != C.DNSFakeIP {
		t.Errorf("dns = %v, want fake-ip so proxied names reach the server unresolved", cfg.DNS.EnhancedMode)
	}
}

func TestLockdownForcesTheTunAndCapturesIPv6(t *testing.T) {
	withLockdown(t)

	tun := loadLockedProfile(t, leakyProfile).General.Tun

	if !tun.Enable || !tun.AutoRoute || !tun.StrictRoute {
		t.Errorf("tun enable %v auto-route %v strict-route %v, want all on", tun.Enable, tun.AutoRoute, tun.StrictRoute)
	}
	if !slices.Contains(tun.Inet6Address, tunInet6) {
		t.Errorf("inet6 = %v, want %s so IPv6 enters the TUN", tun.Inet6Address, tunInet6)
	}
	if want := []netip.Prefix{netip.MustParsePrefix("192.168.0.0/16")}; !slices.Equal(tun.RouteExcludeAddress, want) {
		t.Errorf("route-exclude = %v, want only the LAN %v", tun.RouteExcludeAddress, want)
	}
	if len(tun.ExcludeInterface) != 0 {
		t.Errorf("exclude-interface = %v, want none", tun.ExcludeInterface)
	}
}

func TestLockdownGroupHoldsOnlyRealNodes(t *testing.T) {
	withLockdown(t)
	raw := config.DefaultRawConfig()
	raw.Proxy = []map[string]any{
		{"name": "node-a", "type": "naive"},
		{"name": "escape", "type": "direct"},
		{"name": "drop", "type": "reject"},
	}

	group := lockdownGroupMapping(raw)

	if got := group["proxies"]; !slices.Equal(got.([]string), []string{"node-a"}) {
		t.Errorf("members = %v, want only node-a", got)
	}
	if group["empty-fallback"] != "REJECT" {
		t.Errorf("empty-fallback = %v, want REJECT rather than COMPATIBLE, which dials direct", group["empty-fallback"])
	}
}

func TestLockdownRejectsEverythingWithoutNodes(t *testing.T) {
	withLockdown(t)

	group := lockdownGroupMapping(config.DefaultRawConfig())

	if got := group["proxies"]; !slices.Equal(got.([]string), []string{"REJECT"}) {
		t.Errorf("members = %v, want REJECT", got)
	}
}

func TestLockdownRoutingFollowsTheHostMode(t *testing.T) {
	if routingOf(tunnel.Global) != routingGlobal || routingOf(tunnel.Direct) != routingGlobal {
		t.Error("global and direct must both route everything through the proxy")
	}
	if routingOf(tunnel.Rule) != routingChina {
		t.Error("rule mode is Myntra's China-direct routing")
	}
	china := lockdownRules(routingChina)
	if !slices.Contains(china, "GEOSITE,cn,DIRECT") || china[len(china)-1] != "MATCH,"+lockdownGroup {
		t.Errorf("china rules = %v", china)
	}
}

func TestLockdownKeepsOnlyLocalExclusions(t *testing.T) {
	got := keepLocalPrefixes([]netip.Prefix{
		netip.MustParsePrefix("10.1.0.0/16"),
		netip.MustParsePrefix("0.0.0.0/0"),
		netip.MustParsePrefix("1.1.1.1/32"),
		netip.MustParsePrefix("fe80::/64"),
	})

	want := []netip.Prefix{netip.MustParsePrefix("10.1.0.0/16"), netip.MustParsePrefix("fe80::/64")}
	if !slices.Equal(got, want) {
		t.Errorf("kept = %v, want %v", got, want)
	}
}
