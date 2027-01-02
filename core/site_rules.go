package core

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"regexp"
	"slices"
	"strings"
	"sync/atomic"

	"github.com/metacubex/mihomo/config"
)

// The app sends the lines of planSiteRules in a comment that opens config.yaml:
// every parser skips it, and no profile writes the first line of that file.
const (
	sitesMark       = "# myntra-sites: "
	sitesVersion    = "v1."
	siteGroupPrefix = lockdownGroup + " Site "
)

var (
	activeSites atomic.Pointer[sitePlan]

	siteEnds = map[string]string{
		"refuse": "REJECT",
		"reject": "REJECT",
		"home":   lockdownGroup,
		"udp":    udpCarrierName,
		"guard":  safeguardGroup,
		"direct": "DIRECT",
	}

	leavingSiteGroup = regexp.MustCompile(siteGroupPrefix + `\d+\[(.+)\]`)
	siteGroupAlone   = regexp.MustCompile(siteGroupPrefix + `\d+ ?`)
)

type sitePlan struct {
	Site   []siteLine  `json:"site"`
	Frozen []siteLine  `json:"frozen"`
	Groups []siteGroup `json:"groups"`
	Direct []string    `json:"direct"`
}

type siteLine struct {
	Head string `json:"head"`
	End  string `json:"end"`
	Tail string `json:"tail"`
	// Exposed lines are for a desktop run without the TUN.
	Exposed bool `json:"exposed"`
}

type siteGroup struct {
	ID     string `json:"id"`
	Of     string `json:"of"`
	Name   string `json:"name"`
	Filter string `json:"filter"`
}

func currentSites() *sitePlan {
	if sites := activeSites.Load(); sites != nil {
		return sites
	}
	return &sitePlan{}
}

func cutSites(buf []byte) (line, rest []byte) {
	if !bytes.HasPrefix(buf, []byte(sitesMark)) {
		return nil, buf
	}
	end := bytes.IndexByte(buf, '\n') + 1
	if end == 0 {
		end = len(buf)
	}
	return buf[:end], buf[end:]
}

// takeSites puts the plan that opens buf to use. One that reads wrong is an
// error, as it may hold what the person blocked.
func takeSites(buf []byte) ([]byte, error) {
	activeSites.Store(nil)
	line, rest := cutSites(buf)
	if line == nil {
		return rest, nil
	}
	encoded, ok := strings.CutPrefix(strings.TrimSpace(string(line[len(sitesMark):])), sitesVersion)
	if !ok {
		return nil, fmt.Errorf("site rules: not version %q", sitesVersion)
	}
	data, err := base64.RawURLEncoding.DecodeString(strings.TrimRight(encoded, "="))
	if err != nil {
		return nil, fmt.Errorf("site rules: %w", err)
	}
	sites := &sitePlan{}
	if err := json.Unmarshal(data, sites); err != nil {
		return nil, fmt.Errorf("site rules: %w", err)
	}
	for _, line := range slices.Concat(sites.Site, sites.Frozen) {
		if sites.endOf(line) == "" || line.Head == "" {
			return nil, fmt.Errorf("site rules: %q goes to %q", line.Head, line.End)
		}
	}
	activeSites.Store(sites)
	return rest, nil
}

func (s *sitePlan) endOf(line siteLine) string {
	if slices.ContainsFunc(s.Groups, func(group siteGroup) bool { return group.ID == line.End }) {
		return siteGroupPrefix + strings.TrimPrefix(line.End, "g")
	}
	return siteEnds[line.End]
}

func (s *sitePlan) render(lines []siteLine) []string {
	var rules []string
	for _, line := range lines {
		if line.Exposed {
			continue
		}
		rule := line.Head + "," + s.endOf(line)
		if line.Tail != "" {
			rule += "," + line.Tail
		}
		rules = append(rules, rule)
	}
	return rules
}

func (s *sitePlan) rules() []string { return s.render(s.Site) }

func (s *sitePlan) addTo(raw *config.RawConfig) {
	raw.Rule = slices.Concat(s.render(s.Frozen), raw.Rule)
	for _, group := range s.Groups {
		mapping := map[string]any{"name": siteGroupPrefix + strings.TrimPrefix(group.ID, "g"), "type": "select", "hidden": true}
		if group.Of == "nested" {
			mapping["include-all-providers"] = true
			mapping["filter"] = group.Filter
		} else {
			mapping["proxies"] = []string{group.Name}
		}
		raw.ProxyGroup = append(raw.ProxyGroup, mapping)
	}
}

func isSiteGroup(name string) bool { return strings.HasPrefix(name, siteGroupPrefix) }

func withoutSiteGroups(names []string) []string {
	if !slices.ContainsFunc(names, isSiteGroup) {
		return names
	}
	return slices.DeleteFunc(slices.Clone(names), isSiteGroup)
}

func withoutSiteNames(text string) string {
	if !strings.Contains(text, siteGroupPrefix) {
		return text
	}
	return siteGroupAlone.ReplaceAllString(leavingSiteGroup.ReplaceAllString(text, "$1"), "")
}

func isSiteNamed(mapping map[string]any) bool {
	name, _ := mapping["name"].(string)
	return isSiteGroup(name)
}

// A direct site is asked through the server all the same, or the resolver near
// the person would learn what their own address is about to open. One under .cn
// is left to it, which finds the closer copy of the site.
func directSitePolicy(dns *config.RawDNS, sites []string) {
	var through []string
	for _, nameserver := range remoteNameservers {
		through = append(through, nameserver+"#"+lockdownGroup)
	}
	for _, site := range sites {
		if strings.HasSuffix(site, ".cn") {
			continue
		}
		dns.DirectNameServerFollowPolicy = true
		dns.NameServerPolicy.Store(site, slices.Clone(through))
	}
}
