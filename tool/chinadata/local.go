package main

import (
	"fmt"
	"net/netip"
	"os"
	"strconv"
	"strings"
)

const (
	networkAbroad   = "abroad"
	networkMainland = "mainland"
	networkTencent  = "tencent"
)

// localRules is core/geodata/rules.txt: what this repository decides on top of the sources.
type localRules struct {
	proxySites, directSites []string
	networks                map[uint32]string
	prefixes                map[string]spans
	tencentHolders          []address
}

func readLocalRules(path string) (*localRules, error) {
	text, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	out := &localRules{networks: map[uint32]string{}, prefixes: map[string]spans{}}
	number := 0
	for line := range strings.Lines(string(text)) {
		number++
		line, _, _ = strings.Cut(line, "#")
		fields := strings.Fields(line)
		if len(fields) == 0 {
			continue
		}
		if len(fields) < 2 {
			return nil, fmt.Errorf("%s:%d: %q names nothing", path, number, fields[0])
		}
		for _, value := range fields[1:] {
			if err := out.add(fields[0], value); err != nil {
				return nil, fmt.Errorf("%s:%d: %w", path, number, err)
			}
		}
	}
	return out, nil
}

func (l *localRules) add(verb, value string) error {
	switch verb {
	case "proxy":
		l.proxySites = append(l.proxySites, value)
	case "direct":
		l.directSites = append(l.directSites, value)
	case networkAbroad, networkMainland, networkTencent:
		if prefix, err := netip.ParsePrefix(value); err == nil {
			l.prefixes[verb] = append(l.prefixes[verb], prefixSpan(prefix))
			return nil
		}
		number, found := strings.CutPrefix(value, "AS")
		network, err := strconv.ParseUint(number, 10, 32)
		if !found || err != nil {
			return fmt.Errorf("%q is neither a prefix nor an AS number", value)
		}
		l.networks[uint32(network)] = verb
	case "tencent-holder":
		ip, err := netip.ParseAddr(value)
		if err != nil {
			return err
		}
		l.tencentHolders = append(l.tencentHolders, toAddress(ip))
	default:
		return fmt.Errorf("unknown rule %q", verb)
	}
	return nil
}
