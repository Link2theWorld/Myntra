package core

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strings"
	"testing"
	"time"

	P "github.com/metacubex/mihomo/component/process"
	"github.com/metacubex/mihomo/config"
	C "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel"
	"github.com/metacubex/mihomo/tunnel/statistic"
	"go.yaml.in/yaml/v3"
)

const siteProfile = `
mode: rule
proxies:
  - {name: Tokyo, type: http, server: 192.0.2.1, port: 443}
  - {name: "US, Los Angeles 01", type: http, server: 192.0.2.3, port: 443}
  - {name: escape, type: direct}
proxy-groups:
  - {name: Proxy, type: select, proxies: [Tokyo, DIRECT]}
  - {name: Abroad, type: select, proxies: [DIRECT, escape, "US, Los Angeles 01"]}
  - {name: Other, type: select, proxies: [DIRECT, Tokyo]}
rules:
  - DOMAIN-SUFFIX,blocked.example,DIRECT
  - MATCH,Proxy
`

func planLine(t *testing.T, plan any) string {
	t.Helper()
	data, err := json.Marshal(plan)
	if err != nil {
		t.Fatalf("marshal plan: %v", err)
	}
	return sitesMark + sitesVersion + base64.URLEncoding.EncodeToString(data) + "\n"
}

func to(end string, heads ...string) []siteLine {
	lines := make([]siteLine, 0, len(heads))
	for _, head := range heads {
		lines = append(lines, siteLine{Head: head, End: end})
	}
	return lines
}

func withSites(t *testing.T) {
	t.Helper()
	withLockdown(t)
	withEmptyHomeDir(t)
	onPhone := lanRejected
	lanRejected = false
	t.Cleanup(func() {
		lanRejected = onPhone
		activeSites.Store(nil)
		activePins.Store(nil)
	})
}

func routeWithSites(t *testing.T, plan sitePlan) (*config.Config, func(*C.Metadata) C.Proxy) {
	t.Helper()
	withSites(t)
	cfg := loadLockedProfile(t, planLine(t, plan)+siteProfile)
	keepTunnel(t)
	tunnel.UpdateProxies(cfg.Proxies, cfg.Providers)
	tunnel.UpdateRules(cfg.Rules, cfg.SubRules, cfg.RuleProviders)
	// Linux finds some process of the machine behind the empty source port.
	finding := tunnel.FindProcessMode()
	tunnel.SetFindProcessMode(P.FindProcessOff)
	t.Cleanup(func() { tunnel.SetFindProcessMode(finding) })
	return cfg, func(metadata *C.Metadata) C.Proxy {
		t.Helper()
		proxy, err := tunnel.ResolveRoute(metadata)
		if err != nil {
			t.Fatalf("ResolveRoute(%s) = %v", metadata.RemoteAddress(), err)
		}
		return proxy
	}
}

type siteSample struct {
	Name      string `json:"name"`
	Outbounds struct {
		Servers []map[string]any `json:"servers"`
		Groups  []struct {
			Name    string   `json:"name"`
			Type    string   `json:"type"`
			Members []string `json:"members"`
			Runtime bool     `json:"runtime"`
		} `json:"groups"`
		Nested bool   `json:"nested"`
		Match  string `json:"match"`
	} `json:"outbounds"`
	Outcomes struct {
		Mobile struct {
			Plan   json.RawMessage `json:"plan"`
			Site   []string        `json:"site"`
			Frozen []string        `json:"frozen"`
		} `json:"mobile"`
	} `json:"outcomes"`
}

func (s siteSample) profile(t *testing.T) string {
	t.Helper()
	groups := []map[string]any{}
	for _, group := range s.Outbounds.Groups {
		groups = append(groups, map[string]any{
			"name": group.Name, "type": group.Type, "proxies": group.Members, "include-all-providers": group.Runtime,
			"url": "http://192.0.2.9/", "interval": 300,
		})
	}
	for _, server := range s.Outbounds.Servers {
		server["uuid"], server["password"] = "2a70e3a9-b4ce-4f20-908d-e99950a0a611", "secret"
		server["cipher"], server["alterId"] = "auto", 0
	}
	document := map[string]any{
		"mode":         "rule",
		"proxies":      s.Outbounds.Servers,
		"proxy-groups": groups,
		"rules":        []string{"MATCH," + s.Outbounds.Match},
	}
	if s.Outbounds.Nested {
		document["proxy-providers"] = map[string]any{"nested": map[string]any{
			"type": "inline",
			"payload": []map[string]any{
				{"name": "直连 (里层)", "type": "direct"},
				{"name": "Tokyo", "type": "http", "server": "192.0.2.1", "port": 443},
			},
		}}
	}
	data, err := yaml.Marshal(document)
	if err != nil {
		t.Fatalf("marshal profile: %v", err)
	}
	return string(data)
}

func TestSiteRulesComeToTheLinesTheAppWorkedOut(t *testing.T) {
	data, err := os.ReadFile("../test/fixtures/site_rules.json")
	if err != nil {
		t.Fatal(err)
	}
	var samples []siteSample
	if err := json.Unmarshal(data, &samples); err != nil {
		t.Fatal(err)
	}
	for i, sample := range samples {
		t.Run(sample.Name, func(t *testing.T) {
			withSites(t)
			want := sample.Outcomes.Mobile
			cfg := loadLockedProfile(t, planLine(t, want.Plan)+sample.profile(t))

			sites := currentSites()
			if got := sites.rules(); !slices.Equal(got, want.Site) {
				t.Errorf("site lines = %q, want %q", got, want.Site)
			}
			if got := sites.render(sites.Frozen); !slices.Equal(got, want.Frozen) {
				t.Errorf("frozen lines = %q, want %q", got, want.Frozen)
			}
			lan := lockdownLanRuleEnd()
			added := cfg.Rules[lan : lan+len(want.Site)]
			if got, want := adaptersOf(added), targetsOf(want.Site); !slices.Equal(got, want) {
				t.Errorf("rules after the LAN's go to %v, want %v", got, want)
			}
			for _, pin := range currentPins() {
				if !slices.Contains(want.Frozen, pin) {
					t.Errorf("pinned %q, want only frozen rules", pin)
				}
			}
			if i < 4 && slices.Contains(adaptersOf(added), "DIRECT") {
				t.Errorf("rules = %v, want none that leaves directly", ruleStrings(cfg))
			}
			for name, proxy := range cfg.Proxies {
				if exit := exitOf(proxy); isSiteGroup(name) && slices.Contains([]C.AdapterType{C.Direct, C.Compatible, C.Pass}, exit.Type()) {
					t.Errorf("%s leaves by %s", name, exit.Name())
				}
			}
		})
	}
}

func TestSiteRulesDecideBetweenTheLANAndTheSafeguardedSet(t *testing.T) {
	plan := sitePlan{
		Site: slices.Concat(
			to("direct", "AND,((DOMAIN,www.bank.example),(NETWORK,TCP),(DST-PORT,443))"),
			to("refuse", "DOMAIN-SUFFIX,blocked.example"),
			to("g1", "DOMAIN-SUFFIX,la.example"), to("refuse", "DOMAIN-SUFFIX,la.example"),
			to("g2", "DOMAIN-SUFFIX,abroad.example"), to("refuse", "DOMAIN-SUFFIX,abroad.example"),
			to("guard", "DOMAIN-SUFFIX,challenges.cloudflare.com"),
			to("home", "DOMAIN-SUFFIX,cloudflare.com"),
		),
		Groups: []siteGroup{
			{ID: "g1", Of: "server", Name: "US, Los Angeles 01"},
			{ID: "g2", Of: "group", Name: "Abroad"},
			{ID: "g3", Of: "server", Name: "Tokyo"},
		},
	}
	_, route := routeWithSites(t, plan)

	for host, want := range map[string]string{
		"www.bank.example":          "DIRECT",
		"a.blocked.example":         "REJECT",
		"la.example":                "US, Los Angeles 01",
		"abroad.example":            "US, Los Angeles 01",
		"blog.cloudflare.com":       "Tokyo",
		"bank.example":              "Tokyo",
		"challenges.cloudflare.com": "Tokyo",
	} {
		if got := exitOf(route(tcpTo(host))).Name(); got != want {
			t.Errorf("%s leaves by %s, want %s", host, got, want)
		}
	}
	if got := route(tcpTo("challenges.cloudflare.com")).Name(); got != safeguardGroup {
		t.Errorf("challenges.cloudflare.com goes to %s, want %s", got, safeguardGroup)
	}
	if lookupProxy(siteGroupPrefix+"3") != nil {
		t.Error("a group no line goes to was made")
	}
	other, ok := lookupProxy("Other").(C.Proxy)
	if !ok || exitOf(other).Type() != C.Direct {
		t.Error("a group the sites do not reach was changed")
	}
}

func TestADirectSiteLeavesClaudeAndEverythingElseWithTheServer(t *testing.T) {
	head := "AND,((DOMAIN-SUFFIX,bank.example),(NETWORK,%s),(DST-PORT,443))"
	_, route := routeWithSites(t, sitePlan{Site: slices.Concat(
		to("guard", "PROCESS-NAME-WILDCARD,claude*", "PROCESS-NAME-WILDCARD,com.anthropic.*"),
		to("direct", fmt.Sprintf(head, "TCP")), to("refuse", fmt.Sprintf(head, "UDP")),
	)})

	for _, test := range []struct {
		metadata C.Metadata
		want     string
	}{
		{C.Metadata{NetWork: C.TCP, Host: "www.bank.example", DstPort: 443, Process: "chrome"}, "DIRECT"},
		{C.Metadata{NetWork: C.TCP, Host: "www.bank.example", DstPort: 443, Process: "Claude Helper"}, safeguardGroup},
		{C.Metadata{NetWork: C.TCP, Host: "www.bank.example", DstPort: 443, Process: "com.anthropic.claude"}, safeguardGroup},
		{C.Metadata{NetWork: C.TCP, Host: "www.bank.example", DstPort: 22}, lockdownGroup},
		{C.Metadata{NetWork: C.UDP, Host: "www.bank.example", DstPort: 443}, "REJECT"},
		{C.Metadata{NetWork: C.UDP, Host: "www.bank.example", DstPort: 3478}, udpCarrierName},
		{C.Metadata{NetWork: C.TCP, Host: "other.example", DstPort: 443}, lockdownGroup},
	} {
		if got := route(&test.metadata).Name(); got != test.want {
			t.Errorf("%s from %q goes to %s, want %s", test.metadata.RemoteAddress(), test.metadata.Process, got, test.want)
		}
	}
}

func TestNestedServersAreFoundByTheirWholeName(t *testing.T) {
	withSites(t)
	names := []string{"US, LA", "back`tick", "a.b|(c)+$^[d]", "plain", "plain 2", " spaced "}
	filters := []string{`^US, LA$`, `^back\x60tick$`, `^a\.b\|\(c\)\+\$\^\[d\]$`, `^plain$`, `^plain 2$`, `^ *spaced *$`}
	var payload, heads []string
	plan := sitePlan{}
	for i, name := range names {
		quoted, _ := json.Marshal(name)
		payload = append(payload, fmt.Sprintf("{name: %s, type: http, server: 192.0.2.%d, port: 443}", quoted, i+1))
		id := fmt.Sprintf("g%d", i+1)
		heads = append(heads, fmt.Sprintf("DOMAIN,n%d.example", i+1))
		plan.Site = append(plan.Site, to(id, heads[i])...)
		plan.Groups = append(plan.Groups, siteGroup{ID: id, Of: "nested", Name: name, Filter: filters[i]})
	}
	plan.Site = append(plan.Site, to("g7", "DOMAIN,gone.example")...)
	plan.Groups = append(plan.Groups, siteGroup{ID: "g7", Of: "nested", Name: "escape", Filter: "^escape$"})
	cfg := loadLockedProfile(t, planLine(t, plan)+`
proxy-providers:
  nested: {type: inline, payload: [`+strings.Join(payload, ", ")+`, {name: escape, type: direct}]}
rules: ["MATCH,DIRECT"]
`)
	keepTunnel(t)
	tunnel.UpdateProxies(cfg.Proxies, cfg.Providers)

	for i, want := range append(slices.Clone(names), "REJECT") {
		if got := exitOf(lookupProxy(fmt.Sprintf("%s%d", siteGroupPrefix, i+1))).Name(); got != want {
			t.Errorf("group %d leaves by %q, want %q", i+1, got, want)
		}
	}
}

func TestSiteRulesStayInTheConfigThatLoadsAlone(t *testing.T) {
	withSites(t)
	plan := sitePlan{
		Site:   slices.Concat(to("g1", "DOMAIN-SUFFIX,la.example"), to("refuse", "DOMAIN-SUFFIX,la.example", "DOMAIN,ads.example")),
		Frozen: to("reject", "DOMAIN-KEYWORD,tracker"),
		Groups: []siteGroup{{ID: "g1", Of: "server", Name: "US, Los Angeles 01"}},
	}
	line := planLine(t, plan)
	smuggled := planLine(t, sitePlan{Site: to("direct", "DOMAIN-SUFFIX,smuggled.example")})
	profile := smuggled + "myntra-sites: {site: []}\n" + strings.Replace(
		siteProfile, "proxies:\n", smuggled+"proxies:\n  "+smuggled, 1,
	)
	configPath := runningConfigPath()
	base := &SetupBase{Path: filepath.Join(filepath.Dir(configPath), "profile.yaml"), Overlay: line + "mode: rule\n"}
	if err := os.WriteFile(base.Path, []byte(profile), 0o600); err != nil {
		t.Fatal(err)
	}

	merged, err := loadConfigWithBase(base, configPath)
	if err != nil {
		t.Fatalf("loadConfigWithBase = %v", err)
	}
	want := ruleStrings(merged)
	if !slices.Contains(want, "Domain,ads.example,REJECT") || !slices.Contains(want, "DomainKeyword,tracker,REJECT") {
		t.Errorf("rules = %v, want the site's and the frozen one", want)
	}
	written, err := os.ReadFile(configPath)
	if err != nil || !strings.HasPrefix(string(written), line) {
		t.Errorf("config.yaml opens with %.60q, want the plan", written)
	}
	activeSites.Store(nil)
	alone, err := loadConfig(configPath)
	if err != nil {
		t.Fatalf("loadConfig(config.yaml) = %v", err)
	}
	if got := ruleStrings(alone); !slices.Equal(got, want) {
		t.Errorf("read alone the rules are %v, want %v", got, want)
	}

	shown, err := handleBuildProfile(base)
	if err != nil {
		t.Fatalf("handleBuildProfile = %v", err)
	}
	if preview, err := os.ReadFile(shown); err != nil || strings.HasPrefix(string(preview), sitesMark) {
		t.Errorf("the preview opens with %.60q, %v", preview, err)
	}

	base.Overlay = "mode: rule\n"
	plain, err := loadConfigWithBase(base, configPath)
	if err != nil {
		t.Fatalf("loadConfigWithBase without rules = %v", err)
	}
	if got := ruleStrings(plain); slices.ContainsFunc(got, func(rule string) bool {
		return strings.Contains(rule, "ads.example") || strings.Contains(rule, "tracker") || strings.Contains(rule, "smuggled")
	}) {
		t.Errorf("rules = %v, want none of the last profile's or the subscription's", got)
	}
}

func TestSiteRulesThatReadWrongRefuseTheConfig(t *testing.T) {
	good := planLine(t, sitePlan{Site: to("direct", "DOMAIN,www.bank.example")})
	for name, line := range map[string]string{
		"cut short":         good[:len(good)/2] + "\n",
		"not base64":        sitesMark + sitesVersion + "%%%\n",
		"a newer version":   strings.Replace(good, sitesVersion, "v2.", 1),
		"an unknown end":    planLine(t, sitePlan{Site: to("elsewhere", "DOMAIN,a.example")}),
		"a group not there": planLine(t, sitePlan{Site: to("g1", "DOMAIN,a.example")}),
		"a broken rule":     planLine(t, sitePlan{Site: to("refuse", "AND,((DOMAIN,a.example")}),
		"no rule":           planLine(t, sitePlan{Site: to("refuse", "")}),
	} {
		t.Run(name, func(t *testing.T) {
			withSites(t)
			path := filepath.Join(t.TempDir(), "config.yaml")
			if err := os.WriteFile(path, []byte(line+siteProfile), 0o600); err != nil {
				t.Fatal(err)
			}
			if cfg, err := loadConfig(path); err == nil {
				t.Errorf("loadConfig took it: %v", ruleStrings(cfg))
			}
		})
	}
}

func TestARefusedConfigLeavesNoSiteRulesBehind(t *testing.T) {
	withSites(t)
	setLockdown(false)
	withCurrentConfig(t, nil)
	keepTunnel(t)
	plan := planLine(t, sitePlan{Site: to("direct", "DOMAIN,www.bank.example")})
	if err := os.WriteFile(runningConfigPath(), []byte(plan+"proxies: [unterminated\n"), 0o600); err != nil {
		t.Fatal(err)
	}

	err := applyConfig(&SetupParams{})

	var methodErr *MethodError
	if !errors.As(err, &methodErr) || methodErr.Code != "config_rejected" {
		t.Fatalf("applyConfig = %v, want a config_rejected error", err)
	}
	if got := currentSites(); !reflect.DeepEqual(got, &sitePlan{}) {
		t.Errorf("site rules in use = %+v, want none", got)
	}
}

func TestSiteRulesSurviveASwitchOfTheMode(t *testing.T) {
	_, route := routeWithSites(t, sitePlan{Site: slices.Concat(
		to("refuse", "DOMAIN-SUFFIX,taobao.com"),
		to("direct", "AND,((DOMAIN,www.bank.example),(NETWORK,TCP),(DST-PORT,443))"),
	)})
	check := func(mode string, baidu string) {
		t.Helper()
		for host, want := range map[string]string{
			"www.taobao.com": "REJECT", "www.bank.example": "DIRECT", "www.baidu.com": baidu, "claude.ai": safeguardGroup,
		} {
			if got := route(tcpTo(host)).Name(); got != want {
				t.Errorf("%s: %s goes to %s, want %s", mode, host, got, want)
			}
		}
	}
	check("as loaded", "DIRECT")
	for _, step := range []struct {
		mode  tunnel.TunnelMode
		baidu string
	}{{tunnel.Global, lockdownGroup}, {tunnel.Rule, "DIRECT"}} {
		if moved, err := switchRouting(step.mode); err != nil || !moved {
			t.Fatalf("switchRouting(%s) = %t, %v", step.mode, moved, err)
		}
		check(step.mode.String(), step.baidu)
	}
}

func TestDirectSitesAreAskedThroughTheServer(t *testing.T) {
	withSites(t)
	plain := lockdownDNS()
	if plain.DirectNameServerFollowPolicy {
		t.Error("without direct sites the direct resolver follows the policy")
	}

	activeSites.Store(&sitePlan{Direct: []string{"+.bank.example", "www.shop.example", "+.taobao.cn"}})
	dns := lockdownDNS()

	if !dns.DirectNameServerFollowPolicy {
		t.Error("the direct resolver ignores the policy")
	}
	through := []string{"https://1.1.1.1/dns-query#Myntra", "https://8.8.8.8/dns-query#Myntra"}
	for site, want := range map[string]any{"+.bank.example": through, "www.shop.example": through, "+.taobao.cn": nil} {
		if got, _ := dns.NameServerPolicy.Load(site); !reflect.DeepEqual(got, want) {
			t.Errorf("%s is asked at %v, want %v", site, got, want)
		}
	}
	if !slices.Equal(dns.DirectNameServer, chinaNameservers) {
		t.Errorf("direct nameservers = %v, want them kept for the China-direct sites", dns.DirectNameServer)
	}

	activeSites.Store(&sitePlan{Direct: []string{"+.taobao.cn"}})
	if got := lockdownDNS(); !reflect.DeepEqual(got, plain) {
		t.Errorf("dns = %+v, want it as without direct sites", got)
	}
}

func TestSiteGroupsStayOutOfWhatTheAppLists(t *testing.T) {
	_, route := routeWithSites(t, sitePlan{
		Site:   to("g1", "DOMAIN-SUFFIX,la.example"),
		Groups: []siteGroup{{ID: "g1", Of: "server", Name: "US, Los Angeles 01"}},
	})
	proxy := route(tcpTo("la.example"))
	hidden := siteGroupPrefix + "1"
	if proxy.Name() != hidden {
		t.Fatalf("la.example goes to %s, want %s", proxy.Name(), hidden)
	}

	failed := newFailedRequest(tcpTo("la.example"), nil, proxy, errors.New("refused"), time.Now())
	if want := []string{"US, Los Angeles 01"}; !slices.Equal(failed.Chains, want) {
		t.Errorf("a failed request names %q, want %q", failed.Chains, want)
	}

	chain := []string{"US, Los Angeles 01", hidden}
	info := &statistic.TrackerInfo{Metadata: tcpTo("la.example"), Chain: slices.Clone(chain)}
	data, err := json.Marshal(newConnectionSnapshot(&statistic.Snapshot{Connections: []*statistic.TrackerInfo{info}}))
	if err != nil || strings.Contains(string(data), hidden) || !strings.Contains(string(data), `"chains":["US, Los Angeles 01"]`) {
		t.Errorf("the snapshot is %s, %v", data, err)
	}
	if !slices.Equal(info.Chain, chain) {
		t.Errorf("the Core's own chain became %q", info.Chain)
	}

	listed := handleGetProxies()
	if _, ok := listed.Proxies[hidden]; ok || slices.Contains(listed.All, hidden) {
		t.Errorf("the groups listed are %v", listed.All)
	}
}

func TestAProfileCannotTakeTheNameOfASiteGroup(t *testing.T) {
	withSites(t)
	plan := sitePlan{
		Site:   to("g1", "DOMAIN-SUFFIX,la.example"),
		Groups: []siteGroup{{ID: "g1", Of: "server", Name: "Tokyo"}},
	}
	profile := strings.NewReplacer(
		"  - {name: escape, type: direct}", "  - {name: escape, type: direct}\n  - {name: Myntra Site 1, type: direct}",
		"  - {name: Other,", "  - {name: Myntra Site 2, type: select, proxies: [DIRECT]}\n  - {name: Other,",
	).Replace(siteProfile)

	cfg := loadLockedProfile(t, planLine(t, plan)+profile)

	if got := exitOf(cfg.Proxies[siteGroupPrefix+"1"]).Name(); got != "Tokyo" {
		t.Errorf("the site leaves by %s, want Tokyo", got)
	}
	if cfg.Proxies[siteGroupPrefix+"2"] != nil {
		t.Error("the profile's own group of that name is still there")
	}
}
