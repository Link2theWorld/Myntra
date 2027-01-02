package core

import (
	"crypto/sha256"
	"encoding/hex"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	C "github.com/metacubex/mihomo/constant"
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

	for _, host := range []string{"baidu.com", "www.baidu.com", "qq.com", "weixin.qq.com", "sgshort.wechat.com", "hkshort.weixin.qq.com"} {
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

func TestBrowserUDPNeverGoesDirectToChina(t *testing.T) {
	withEmptyHomeDir(t)
	rules := parsedLockdownRules(t, routingChina)
	targets := map[string]C.Metadata{
		"a cn domain":   {Host: "stun.miwifi.com"},
		"a cn address":  {DstIP: netip.MustParseAddr("223.5.5.5")},
		"Tencent's own": {DstIP: netip.MustParseAddr("43.129.10.20")},
	}
	browsers := []string{
		"Google Chrome Helper", "chrome.exe", "chrome", "com.android.chrome", "msedge.exe", "msedgewebview2.exe",
		"Microsoft Edge Helper", "firefox", "firefox.exe", "org.mozilla.firefox", "com.apple.WebKit.Networking", "Arc Helper",
		"Brave Browser Helper", "QQBrowser.exe", "360se.exe", "com.sec.android.app.sbrowser", "com.UCMobile",
		"ai.perplexity.comet", "org.mozilla.fenix", "org.mozilla.focus", "net.waterfox.android.release", "sogou.mobile.explorer",
	}
	others := []string{"", "WeChat", "Weixin.exe", "com.tencent.mm", "TencentMeeting", "QQ", "Feishu Helper", "QuarkCloudDrive", "Archive Utility"}
	for name, target := range targets {
		route := func(network C.NetWork, port uint16, process string) string {
			metadata := target
			metadata.NetWork, metadata.DstPort, metadata.Process = network, port, process
			return routeOf(rules, &metadata)
		}
		for _, process := range browsers {
			if got := route(C.UDP, 3478, process); got != udpCarrierName {
				t.Errorf("%s sends UDP to %s through %q, want %s", process, name, got, udpCarrierName)
			}
			if got := route(C.UDP, 443, process); got != "REJECT" {
				t.Errorf("%s sends QUIC to %s through %q, want it refused so the browser falls back to TCP", process, name, got)
			}
			if got := route(C.TCP, 443, process); got != "DIRECT" {
				t.Errorf("%s sends TCP to %s through %q, want DIRECT", process, name, got)
			}
		}
		for _, process := range others {
			if got := route(C.UDP, 3478, process); got != "DIRECT" {
				t.Errorf("%q sends UDP to %s through %q, want DIRECT", process, name, got)
			}
		}
	}
	abroad := &C.Metadata{NetWork: C.UDP, Host: "stun.l.google.com", DstPort: 19302, Process: "chrome"}
	if got := routeOf(rules, abroad); got != udpCarrierName {
		t.Errorf("a browser's UDP abroad goes through %q, want %s", got, udpCarrierName)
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

type chinaCase struct {
	direct bool
	target string
}

func (c chinaCase) metadata() *C.Metadata {
	if ip, err := netip.ParseAddr(c.target); err == nil {
		return &C.Metadata{NetWork: C.TCP, DstIP: ip, DstPort: 443}
	}
	return tcpTo(c.target)
}

func chinaGoldenCorpus(t *testing.T) []chinaCase {
	t.Helper()
	raw, err := os.ReadFile(filepath.Join("testdata", "china_direct.txt"))
	if err != nil {
		t.Fatal(err)
	}
	var cases []chinaCase
	for i, line := range strings.Split(string(raw), "\n") {
		fields := strings.Fields(line)
		if len(fields) == 0 || strings.HasPrefix(fields[0], "#") {
			continue
		}
		if len(fields) < 2 || (fields[0] != "direct" && fields[0] != "proxy") {
			t.Fatalf("china_direct.txt:%d: %q is not \"direct|proxy <hosts or addresses>\"", i+1, line)
		}
		for _, target := range fields[1:] {
			cases = append(cases, chinaCase{direct: fields[0] == "direct", target: target})
		}
	}
	if len(cases) == 0 {
		t.Fatal("china_direct.txt holds no case")
	}
	return cases
}

func sendsDirect(rules []C.Rule, metadata *C.Metadata) bool {
	return slices.ContainsFunc(rules, func(rule C.Rule) bool {
		matched, _ := rule.Match(metadata, C.RuleMatchHelper{})
		return matched
	})
}

func TestEmbeddedChinaRulesMatchTheGoldenCorpus(t *testing.T) {
	rules, err := chinaDirectRules()
	if err != nil {
		t.Fatalf("chinaDirectRules: %v", err)
	}
	for _, c := range chinaGoldenCorpus(t) {
		if got := sendsDirect(rules, c.metadata()); got != c.direct {
			t.Errorf("%s goes direct = %v, want %v", c.target, got, c.direct)
		}
	}
}

func TestEmbeddedChinaGeodataIsWhatItsSourceRecords(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("geodata", "SOURCE"))
	if err != nil {
		t.Fatal(err)
	}
	recorded := map[string]string{}
	for _, line := range strings.Split(string(raw), "\n") {
		if fields := strings.Fields(line); len(fields) == 2 {
			recorded[fields[0]] = fields[1]
		}
	}
	for name, data := range map[string][]byte{"cn_domain.mrs": embeddedChinaDomainMRS, "cn_ip.mrs": embeddedChinaIPMRS} {
		sum := sha256.Sum256(data)
		if got := hex.EncodeToString(sum[:]); got != recorded[name] {
			t.Errorf("%s has sha256 %s, core/geodata/SOURCE records %q: rebuild with tool/chinadata", name, got, recorded[name])
		}
	}
}
