package main

import (
	"bufio"
	"bytes"
	"compress/gzip"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"io"
	"net/netip"
	"slices"
	"strconv"
	"strings"
)

// block is one line of APNIC's table: who holds which addresses, and the economy they were registered in.
type block struct {
	span
	economy, holder string
}

func gunzip(packed []byte) ([]byte, string, error) {
	r, err := gzip.NewReader(bytes.NewReader(packed))
	if err != nil {
		return nil, "", err
	}
	data, err := io.ReadAll(r)
	if err != nil {
		return nil, "", err
	}
	sum := sha256.Sum256(data)
	return data, hex.EncodeToString(sum[:]), nil
}

func readBlocks(table []byte) ([]block, error) {
	var out []block
	lines := bufio.NewScanner(bytes.NewReader(table))
	for lines.Scan() {
		f := strings.Split(lines.Text(), "|")
		if len(f) < 8 || f[0] != "apnic" || f[6] != "allocated" && f[6] != "assigned" {
			continue
		}
		ip, err := netip.ParseAddr(f[3])
		size, sizeErr := strconv.ParseUint(f[4], 10, 64)
		switch {
		case f[2] == "ipv4" && err == nil && sizeErr == nil && ip.Is4() && size > 0:
			from := toAddress(ip)
			out = append(out, block{span{from, from.plus(address{0, size - 1})}, f[1], f[7]})
		case f[2] == "ipv6" && err == nil && sizeErr == nil && ip.Is6() && size > 0 && size <= 128:
			out = append(out, block{prefixSpan(netip.PrefixFrom(ip, int(size))), f[1], f[7]})
		case f[2] != "asn":
			return nil, fmt.Errorf("cannot read %q", lines.Text())
		}
	}
	if len(out) == 0 {
		return nil, fmt.Errorf("the table holds no block")
	}
	slices.SortFunc(out, func(a, b block) int { return a.from.compare(b.from) })
	return out, lines.Err()
}

func spansOf(blocks []block, keep func(block) bool) spans {
	var out spans
	for _, one := range blocks {
		if keep(one) {
			out = append(out, one.span)
		}
	}
	return out.union()
}

const mainlandEconomy = "CN"

func mainlandAddresses(blocks []block, routes *routeNotes, local *localRules) spans {
	registered := spansOf(blocks, func(b block) bool { return b.economy == mainlandEconomy })
	used := append(registered.without(routes.abroad), routes.mainland...).union()
	return append(used.without(local.prefixes[networkAbroad].union()), local.prefixes[networkMainland]...).union()
}

// tencentHolders finds who holds the addresses the local rules name. APNIC may give a holder another id in another
// day's table, so the rules cannot name the id itself.
func tencentHolders(blocks []block, local *localRules) (map[string]bool, error) {
	out := map[string]bool{}
	for _, ip := range local.tencentHolders {
		at := slices.IndexFunc(blocks, func(b block) bool { return b.from.compare(ip) <= 0 && ip.compare(b.to) <= 0 })
		if at < 0 {
			return nil, fmt.Errorf("no block holds %v", netip.AddrFrom16(ip.bytes()).Unmap())
		}
		out[blocks[at].holder] = true
	}
	return out, nil
}

func tencentAddresses(blocks []block, routes *routeNotes, local *localRules) (spans, error) {
	holders, err := tencentHolders(blocks, local)
	if err != nil {
		return nil, err
	}
	held := spansOf(blocks, func(b block) bool { return holders[b.holder] && b.from.isIPv4() })
	return append(held.without(routes.abroad), local.prefixes[networkTencent]...).union(), nil
}
