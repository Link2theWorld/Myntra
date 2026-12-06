package core

import (
	"maps"
	"slices"

	"github.com/metacubex/mihomo/config"
	"github.com/metacubex/mihomo/constant/features"
	"github.com/metacubex/mihomo/log"
)

// mihomo parses such a node into an error that rejects the whole profile.
var compiledOutTypes = func() (types []string) {
	if features.NoEasyTier {
		types = append(types, "easytier")
	}
	if features.NoZeroTier {
		types = append(types, "zerotier")
	}
	return types
}()

func skipCompiledOutNodes(raw *config.RawConfig) {
	skipped := map[string]bool{}
	for found := true; found; {
		found = false
		raw.Proxy = slices.DeleteFunc(raw.Proxy, func(proxy map[string]any) bool {
			name, _ := proxy["name"].(string)
			kind, _ := proxy["type"].(string)
			chain, _ := proxy["dialer-proxy"].(string)
			switch {
			case slices.Contains(compiledOutTypes, kind):
				log.Warnln("[APP] proxy %s skipped: %s is not built into this core", name, kind)
			case chain != "" && skipped[chain]:
				log.Warnln("[APP] proxy %s skipped: its dialer-proxy %s was skipped", name, chain)
			default:
				return false
			}
			skipped[name], found = true, true
			return true
		})
	}
	if len(skipped) == 0 {
		return
	}
	for i, group := range raw.ProxyGroup {
		members := stringsOf(group["proxies"])
		if !slices.ContainsFunc(members, func(name string) bool { return skipped[name] }) {
			continue
		}
		members = slices.DeleteFunc(members, func(name string) bool { return skipped[name] })
		if len(members) == 0 && !takesMembersAtRuntime(group) {
			members = []string{"REJECT"}
		}
		group = maps.Clone(group)
		group["proxies"] = members
		raw.ProxyGroup[i] = group
	}
}
