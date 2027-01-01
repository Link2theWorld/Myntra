package main

import (
	"bufio"
	"bytes"
	"fmt"
	"net/netip"
	"os"
	"sort"
	"strconv"
	"strings"
)

type routeNotes struct{ abroad, mainland, tencent spans }

func readRouteNotes(path string) (*routeNotes, error) {
	text, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	out := &routeNotes{}
	for line := range strings.Lines(string(text)) {
		fields := strings.Fields(line)
		if len(fields) == 0 || strings.HasPrefix(fields[0], "#") {
			continue
		}
		if len(fields) != 2 {
			return nil, fmt.Errorf("%s: cannot read %q", path, strings.TrimSpace(line))
		}
		prefix, err := netip.ParsePrefix(fields[1])
		if err != nil {
			return nil, err
		}
		switch fields[0] {
		case networkAbroad:
			out.abroad = append(out.abroad, prefixSpan(prefix))
		case networkMainland:
			out.mainland = append(out.mainland, prefixSpan(prefix))
		case networkTencent:
			out.tencent = append(out.tencent, prefixSpan(prefix))
		default:
			return nil, fmt.Errorf("%s: %q is not abroad, mainland or tencent", path, fields[0])
		}
	}
	out.abroad, out.mainland, out.tencent = out.abroad.union(), out.mainland.union(), out.tencent.union()
	return out, nil
}

func (r *routeNotes) write(path, head string) error {
	var out bytes.Buffer
	out.WriteString(head)
	for _, part := range []struct {
		name string
		spans
	}{{networkAbroad, r.abroad}, {networkMainland, r.mainland}, {networkTencent, r.tencent}} {
		for _, prefix := range part.prefixes() {
			fmt.Fprintf(&out, "%s %s\n", part.name, prefix)
		}
	}
	return os.WriteFile(path, out.Bytes(), 0o644)
}

// carried is a stretch of addresses one network announces.
type carried struct {
	span
	network uint32
	economy string
}

// readCarried reads IPtoASN's table: first address, last address, AS number, economy of the network, name.
func readCarried(table []byte) ([]carried, error) {
	var out []carried
	lines := bufio.NewScanner(bytes.NewReader(table))
	for lines.Scan() {
		f := strings.SplitN(lines.Text(), "\t", 5)
		if len(f) < 4 {
			return nil, fmt.Errorf("cannot read %q", lines.Text())
		}
		network, err := strconv.ParseUint(f[2], 10, 32)
		if err != nil {
			return nil, err
		}
		if network == 0 {
			continue
		}
		from, err := netip.ParseAddr(f[0])
		if err != nil {
			return nil, err
		}
		to, err := netip.ParseAddr(f[1])
		if err != nil {
			return nil, err
		}
		out = append(out, carried{span{toAddress(from), toAddress(to)}, uint32(network), f[3]})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].from.compare(out[j].from) < 0 })
	return out, lines.Err()
}

// survey compares the registrations with the networks that carry them. A block none of its own networks carry any part of
// is abroad as a whole; otherwise only the parts seen abroad are.
// Of Tencent's blocks abroad only what its own network carries counts, since other people's sites use the rest.
func survey(blocks []block, table []carried, local *localRules) (*routeNotes, error) {
	holders, err := tencentHolders(blocks, local)
	if err != nil {
		return nil, err
	}
	out := &routeNotes{}
	for _, one := range blocks {
		first := sort.Search(len(table), func(i int) bool { return table[i].to.compare(one.from) >= 0 })
		atHome := false
		var away spans
		for _, part := range table[first:] {
			if part.from.compare(one.to) > 0 {
				break
			}
			carriedPart := span{part.from, part.to}
			if carriedPart.from.compare(one.from) < 0 {
				carriedPart.from = one.from
			}
			if carriedPart.to.compare(one.to) > 0 {
				carriedPart.to = one.to
			}
			role := local.networks[part.network]
			switch {
			case one.economy != mainlandEconomy:
				if role == networkMainland {
					out.mainland = append(out.mainland, carriedPart)
				} else if role == networkTencent && holders[one.holder] && one.from.isIPv4() {
					out.tencent = append(out.tencent, carriedPart)
				}
			case role == networkTencent, role == networkMainland, role == "" && part.economy == mainlandEconomy:
				atHome = true
			default:
				away = append(away, carriedPart)
			}
		}
		if len(away) > 0 && !atHome {
			away = spans{one.span}
		}
		out.abroad = append(out.abroad, away...)
	}
	out.abroad, out.mainland, out.tencent = out.abroad.union(), out.mainland.union(), out.tencent.union()
	return out, nil
}
