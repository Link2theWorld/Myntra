package core

import (
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/metacubex/mihomo/component/geodata"
	"github.com/metacubex/mihomo/component/geodata/router"
	_ "github.com/metacubex/mihomo/component/geodata/standard"
	C "github.com/metacubex/mihomo/constant"
	"github.com/oschwald/maxminddb-golang"
)

func TestEmbeddedChinaGeodataWorksWithoutDiskFiles(t *testing.T) {
	withLockdown(t)
	home := withEmptyHomeDir(t)
	// Write corrupt geo files into homeDir to confirm embedded rules never read from it.
	for _, name := range []string{"GEOSITE.dat", "GEOIP.metadb", "GEOIP.dat", "ASN.mmdb"} {
		if err := os.WriteFile(filepath.Join(home, name), []byte("corrupt"), 0o600); err != nil {
			t.Fatal(err)
		}
	}

	profile := `
mode: rule
proxies:
  - {name: node-a, type: socks5, server: 192.0.2.1, port: 1080}
`
	cfg := loadLockedProfile(t, profile)
	if len(cfg.RuleProviders) != 0 {
		t.Errorf("RuleProviders = %v, want none exposed for embedded rules", cfg.RuleProviders)
	}

	for _, host := range []string{"baidu.com", "www.baidu.com", "qq.com", "weixin.qq.com", "rumt-sg.com", "sub.rumt-sg.com"} {
		if got := routeOf(cfg.Rules, tcpTo(host)); got != "DIRECT" {
			t.Errorf("china routes %s to %q, want DIRECT", host, got)
		}
	}
	for _, host := range []string{"google.com", "github.com", "openai.com", "cloudflare.com", "youtube.com"} {
		if got := routeOf(cfg.Rules, tcpTo(host)); got != lockdownGroup {
			t.Errorf("china routes %s to %q, want %s", host, got, lockdownGroup)
		}
	}
	for _, ip := range []string{"114.114.114.114", "223.5.5.5", "119.29.29.29"} {
		meta := &C.Metadata{NetWork: C.TCP, DstIP: netip.MustParseAddr(ip), DstPort: 443}
		if got := routeOf(cfg.Rules, meta); got != "DIRECT" {
			t.Errorf("china routes CN IP %s to %q, want DIRECT", ip, got)
		}
	}
	for _, ip := range []string{"1.1.1.1", "8.8.8.8", "9.9.9.9", "192.0.2.1", "93.184.216.34"} {
		meta := &C.Metadata{NetWork: C.TCP, DstIP: netip.MustParseAddr(ip), DstPort: 443}
		if got := routeOf(cfg.Rules, meta); got != lockdownGroup {
			t.Errorf("china routes non-CN IP %s to %q, want %s", ip, got, lockdownGroup)
		}
	}
	v6CN := &C.Metadata{NetWork: C.TCP, DstIP: netip.MustParseAddr("2400:3200::1"), DstPort: 443}
	if got := routeOf(cfg.Rules, v6CN); got != "REJECT" {
		t.Errorf("china routes IPv6 %s to %q, want REJECT", v6CN.DstIP, got)
	}
}

func TestEmbeddedChinaRulesNeverResolveDNS(t *testing.T) {
	rules, err := chinaDirectRules()
	if err != nil {
		t.Fatalf("chinaDirectRules: %v", err)
	}
	helper := C.RuleMatchHelper{
		ResolveIP: func() {
			t.Fatal("embedded China-direct rule triggered DNS resolution despite no-resolve")
		},
	}
	meta := &C.Metadata{NetWork: C.TCP, Host: "example.com", DstPort: 443}
	for _, rule := range rules {
		if matched, _ := rule.Match(meta, helper); matched {
			t.Errorf("rule %s,%s unexpectedly matched %s", rule.RuleType(), rule.Payload(), meta.Host)
		}
	}
}

func TestEmbeddedChinaGeodataSanityBounds(t *testing.T) {
	data, err := loadChinaGeodata()
	if err != nil {
		t.Fatalf("loadChinaGeodata: %v", err)
	}
	var v4Addrs uint64
	data.cnIPs.Foreach(func(prefix netip.Prefix) bool {
		if prefix.Addr().Is4() {
			v4Addrs += uint64(1) << uint(32-prefix.Bits())
		}
		return true
	})
	if v4Addrs < 100_000_000 || v4Addrs > 500_000_000 {
		t.Errorf("cn_ip.mrs IPv4 address count = %d, outside expected sanity bounds", v4Addrs)
	}
	if data.cnIPs.IsContain(netip.MustParseAddr("0.0.0.0")) {
		t.Error("cn_ip.mrs matched 0.0.0.0")
	}
}

func TestEmbeddedChinaDomainsMatchShippedGeosite(t *testing.T) {
	datPath := filepath.Join("..", "assets", "data", "GEOSITE.dat")
	raw, err := os.ReadFile(datPath)
	if os.IsNotExist(err) {
		t.Skip("assets/data/GEOSITE.dat not present")
	}
	if err != nil {
		t.Fatalf("read GEOSITE.dat: %v", err)
	}

	loader, err := geodata.GetGeoDataLoader("standard")
	if err != nil {
		t.Fatalf("GetGeoDataLoader: %v", err)
	}
	cnDomains, err := loader.LoadSiteByBytes(raw, "cn")
	if err != nil {
		t.Fatalf("load cn: %v", err)
	}
	tencentDomains, err := loader.LoadSiteByBytes(raw, "tencent")
	if err != nil {
		t.Fatalf("load tencent: %v", err)
	}
	cnMatcher, err := router.NewSuccinctMatcherGroup(cnDomains)
	if err != nil {
		t.Fatalf("NewSuccinctMatcherGroup(cn): %v", err)
	}
	tencentMatcher, err := router.NewSuccinctMatcherGroup(tencentDomains)
	if err != nil {
		t.Fatalf("NewSuccinctMatcherGroup(tencent): %v", err)
	}

	data, err := loadChinaGeodata()
	if err != nil {
		t.Fatalf("loadChinaGeodata: %v", err)
	}

	check := func(host string) {
		want := cnMatcher.ApplyDomain(host) || tencentMatcher.ApplyDomain(host)
		got := data.domains.Has(host)
		if got != want {
			t.Errorf("domain %q: embedded=%v, geosite(cn||tencent)=%v", host, got, want)
		}
	}

	for _, list := range [][]*router.Domain{cnDomains, tencentDomains} {
		for _, d := range list {
			switch d.Type {
			case router.Domain_Domain:
				check(d.Value)
				check("sub." + d.Value)
			case router.Domain_Full:
				check(d.Value)
			}
		}
	}
	for _, sample := range []string{
		"bucket.ap-beijing.myqcloud.com",
		"bucket.ap-shanghai.tencentcos.cn",
		"bucket.ap-guangzhou.tencentcos.com",
		"bucket.ap-shenzhen.tencentcos.com.cn",
		"google.com", "www.google.com", "github.com", "api.github.com",
		"openai.com", "cloudflare.com", "youtube.com", "example.com", "bbc.co.uk",
		"not-baidu.com", "baidu.com.evil.test", "qq.com.evil.test",
	} {
		check(sample)
	}
}

func TestEmbeddedChinaIPsMatchShippedMMDB(t *testing.T) {
	mmdbPath := filepath.Join("..", "assets", "data", "GEOIP.metadb")
	if _, err := os.Stat(mmdbPath); os.IsNotExist(err) {
		t.Skip("assets/data/GEOIP.metadb not present")
	}
	db, err := maxminddb.Open(mmdbPath)
	if err != nil {
		t.Fatalf("open GEOIP.metadb: %v", err)
	}
	defer db.Close()

	data, err := loadChinaGeodata()
	if err != nil {
		t.Fatalf("loadChinaGeodata: %v", err)
	}

	hasCN := func(record any) bool {
		switch v := record.(type) {
		case string:
			return strings.EqualFold(v, "cn")
		case []any:
			for _, item := range v {
				if s, ok := item.(string); ok && strings.EqualFold(s, "cn") {
					return true
				}
			}
		}
		return false
	}

	networks := db.Networks(maxminddb.SkipAliasedNetworks)
	checked := 0
	for networks.Next() {
		var record any
		subnet, err := networks.Network(&record)
		if err != nil {
			t.Fatalf("network: %v", err)
		}
		addr, ok := netip.AddrFromSlice(subnet.IP)
		if !ok {
			continue
		}
		addr = addr.Unmap()
		want := hasCN(record)
		got := data.cnIPs.IsContain(addr)
		if got != want {
			t.Errorf("subnet %s (addr %s): embedded=%v, mmdb(CN)=%v", subnet, addr, got, want)
		}
		checked++
	}
	if err := networks.Err(); err != nil {
		t.Fatalf("networks iter: %v", err)
	}
	if checked == 0 {
		t.Fatal("checked 0 networks from GEOIP.metadb")
	}
}
