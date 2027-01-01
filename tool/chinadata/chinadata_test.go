package main

import (
	"archive/tar"
	"bytes"
	"compress/gzip"
	"encoding/binary"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

func prefixes(t *testing.T, list ...string) spans {
	t.Helper()
	var out spans
	for _, text := range list {
		out = append(out, prefixSpan(netip.MustParsePrefix(text)))
	}
	return out.union()
}

func words(s spans) string {
	var out []string
	for _, prefix := range s.prefixes() {
		out = append(out, prefix.String())
	}
	return strings.Join(out, " ")
}

func TestSpans(t *testing.T) {
	cases := []struct{ name, got, want string }{
		{"neighbours merge", words(prefixes(t, "10.0.1.0/24", "10.0.0.0/24", "2001:db8::/33", "2001:db8:8000::/33")),
			"10.0.0.0/23 2001:db8::/32"},
		{"a hole splits", words(prefixes(t, "10.0.0.0/22").without(prefixes(t, "10.0.1.0/24", "10.0.3.0/24"))),
			"10.0.0.0/24 10.0.2.0/24"},
		{"taking all leaves nothing", words(prefixes(t, "10.0.0.0/24").without(prefixes(t, "10.0.0.0/8"))), ""},
		{"both ends are cut", words(prefixes(t, "10.0.0.0/24").without(prefixes(t, "9.0.0.0/8", "10.0.0.0/25", "10.0.0.255/32"))),
			"10.0.0.128/26 10.0.0.192/27 10.0.0.224/28 10.0.0.240/29 10.0.0.248/30 10.0.0.252/31 10.0.0.254/32"},
		{"all of IPv4", words(prefixes(t, "0.0.0.0/0")), "0.0.0.0/0"},
	}
	for _, c := range cases {
		if c.got != c.want {
			t.Errorf("%s: got %q, want %q", c.name, c.got, c.want)
		}
	}
}

// readTrie walks the laid out trie back into the keys, without sharing anything with trie.
func readTrie(t *testing.T, body []byte) []string {
	t.Helper()
	bits := func() func(int) bool {
		count := binary.BigEndian.Uint64(body)
		data := body[8 : 8+8*count]
		body = body[8+8*count:]
		return func(i int) bool { return binary.BigEndian.Uint64(data[i/64*8:])>>(i%64)&1 == 1 }
	}
	ends, shape := bits(), bits()
	if int(binary.BigEndian.Uint64(body)) != len(body)-8 {
		t.Fatal("the letters do not fill the rest of the file")
	}
	letters := body[8:]
	var out []string
	paths := []string{""}
	for node, at := 0, 0; node < len(paths); node++ {
		if ends(node) {
			out = append(out, paths[node])
		}
		for ; !shape(at); at++ {
			paths = append(paths, string(letters[len(paths)-1])+paths[node])
		}
		at++
	}
	if len(paths) != len(letters)+1 {
		t.Fatalf("%d nodes for %d letters", len(paths), len(letters))
	}
	slices.Sort(out)
	return out
}

func TestPackedSitesReadBack(t *testing.T) {
	packed, err := packSites(siteSetOf{"b.test": true, "ab.test": false, "test.b": true}, "a note")
	if err != nil {
		t.Fatal(err)
	}
	kind, entries, note, body, err := unpack(packed)
	if err != nil || kind != siteSet || entries != 3 || note != "a note" {
		t.Fatalf("kind %d, %d entries, note %q, %v", kind, entries, note, err)
	}
	if got := readTrie(t, body); !slices.Equal(got, []string{"+.b.test", "+.test.b", "ab.test", "b.test", "test.b"}) {
		t.Errorf("read back %q", got)
	}
}

func TestPackedAddressesAreMappedPairs(t *testing.T) {
	packed, err := packAddresses(prefixes(t, "2001:db8::/32", "1.2.3.0/24"), "")
	if err != nil {
		t.Fatal(err)
	}
	_, entries, _, body, err := unpack(packed)
	if err != nil || entries != 2 || len(body) != 8+2*32 {
		t.Fatalf("%d entries in %d bytes, %v", entries, len(body), err)
	}
	for i, want := range []string{"::ffff:1.2.3.0", "::ffff:1.2.3.255", "2001:db8::", "2001:db8:ffff:ffff:ffff:ffff:ffff:ffff"} {
		if got, _ := netip.AddrFromSlice(body[8+16*i : 24+16*i]); got != netip.MustParseAddr(want) {
			t.Errorf("address %d is %v, want %s", i, got, want)
		}
	}
}

func archive(t *testing.T, files map[string]string) []byte {
	t.Helper()
	var out bytes.Buffer
	zip := gzip.NewWriter(&out)
	w := tar.NewWriter(zip)
	for name, text := range files {
		if err := w.WriteHeader(&tar.Header{Name: "repo-1/" + name, Size: int64(len(text)), Mode: 0o644}); err != nil {
			t.Fatal(err)
		}
		if _, err := w.Write([]byte(text)); err != nil {
			t.Fatal(err)
		}
	}
	w.Close()
	zip.Close()
	return out.Bytes()
}

func TestMainlandSites(t *testing.T) {
	files := map[string]string{
		"LICENSE":     "the license",
		"README.md":   "unread",
		"data/cn":     "include:shop @-!cn\ninclude:cdn @cn # only the mainland half\ncn\n",
		"data/shop":   "shop.test # a comment\nads.shop.test @ads\nfull:one.test\nshop.hk @!cn\nhk.shop.test @!cn\nproxied.test\n",
		"data/cdn":    "cdn.test @cn\ncdn.invalid\nregexp:^x$ @cn\n",
		"data/guests": "guest.test &cn\n",
	}
	lists, err := readSiteLists(archive(t, files))
	if err != nil {
		t.Fatal(err)
	}
	if again, _ := readSiteLists(archive(t, files)); again.digest != lists.digest || lists.license != "the license" {
		t.Errorf("digest %s then %s, license %q", lists.digest, again.digest, lists.license)
	}
	local := &localRules{proxySites: []string{"proxied.test", "check.test"}, directSites: []string{"cn.proxied.test", "mine.test"}}
	sites, skipped, stuck, err := mainlandSites(lists, local)
	if err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"cn", "a.cn", "shop.test", "x.y.shop.test", "one.test", "cdn.test", "guest.test", "mine.test", "a.cn.proxied.test"} {
		if !sites.has(name) {
			t.Errorf("%s is not in the set", name)
		}
	}
	for _, name := range []string{"x.one.test", "shop.hk", "cdn.invalid", "proxied.test", "us.proxied.test", "check.test", "test", "notshop.test"} {
		if sites.has(name) {
			t.Errorf("%s is in the set", name)
		}
	}
	if _, listed := sites["ads.shop.test"]; listed {
		t.Error("the set lists a site its parent already covers")
	}
	if !slices.Equal(skipped, []string{"regexp:^x$"}) || !slices.Equal(stuck, []string{"hk.shop.test"}) {
		t.Errorf("skipped %q, stuck %q", skipped, stuck)
	}

	local.proxySites = append(local.proxySites, "check.shop.test")
	if _, _, _, err := mainlandSites(lists, local); err == nil {
		t.Error("a site that has to be proxied may sit under one that goes direct")
	}
}

const allocations = `2|apnic|20270101|1|19830613|20270101|+1000
apnic|CN|ipv4|10.0.0.0|1024|20110412|allocated|A1
apnic|CN|ipv4|10.1.0.0|512|20110412|assigned|A1
apnic|HK|ipv4|10.2.0.0|256|20110412|allocated|A2
apnic|SG|ipv4|10.3.0.0|512|20110412|allocated|A3
apnic|SG|ipv4|10.4.0.0|256|20110412|allocated|A3
apnic||ipv4|10.5.0.0|256||available|
apnic|CN|ipv6|2001:db8::|32|20110412|allocated|A1
apnic|SG|ipv6|2001:db9::|32|20110412|allocated|A3
apnic|CN|asn|64500|1|20110412|allocated|A1
`

const networks = "10.0.0.0\t10.0.0.255\t64500\tCN\thome\n" +
	"10.0.1.0\t10.0.1.255\t64501\tUS\tleased out\n" +
	"10.0.2.0\t10.0.3.255\t0\tNone\tNot routed\n" +
	"10.1.0.0\t10.1.0.255\t64502\tCN\tregistered at home, run abroad\n" +
	"10.2.0.0\t10.2.0.127\t64503\tHK\tthe company's mainland half\n" +
	"10.3.0.0\t10.3.0.255\t64504\tSG\tTencent\n" +
	"10.3.1.0\t10.3.1.255\t64505\tID\tlent by Tencent\n"

func TestAddressesFollowTheNetworksThatCarryThem(t *testing.T) {
	blocks, err := readBlocks([]byte(allocations))
	if err != nil {
		t.Fatal(err)
	}
	table, err := readCarried([]byte(networks))
	if err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(t.TempDir(), "rules.txt")
	text := "abroad AS64502\nmainland AS64503 # comment\ntencent AS64504\ntencent-holder 10.3.0.9\n" +
		"tencent 192.0.2.0/24\nabroad 10.0.3.0/24\nmainland 10.1.0.7/32\n"
	if err := os.WriteFile(path, []byte(text), 0o600); err != nil {
		t.Fatal(err)
	}
	local, err := readLocalRules(path)
	if err != nil {
		t.Fatal(err)
	}
	found, err := survey(blocks, table, local)
	if err != nil {
		t.Fatal(err)
	}
	if err := found.write(path, routesHead); err != nil {
		t.Fatal(err)
	}
	routes, err := readRouteNotes(path)
	if err != nil {
		t.Fatal(err)
	}
	if got, want := words(routes.abroad), "10.0.1.0/24 10.1.0.0/23 10.3.1.0/24"; got != want {
		t.Errorf("abroad %q, want %q", got, want)
	}
	if got, want := words(mainlandAddresses(blocks, routes, local)), "10.0.0.0/24 10.0.2.0/24 10.1.0.7/32 10.2.0.0/25 2001:db8::/32"; got != want {
		t.Errorf("mainland %q, want %q", got, want)
	}
	tencent, err := tencentAddresses(blocks, routes, local)
	if err != nil {
		t.Fatal(err)
	}
	if got, want := words(tencent), "10.3.0.0/24 10.4.0.0/24 192.0.2.0/24"; got != want {
		t.Errorf("Tencent %q, want %q", got, want)
	}
}

func TestBadRulesAreRefused(t *testing.T) {
	path := filepath.Join(t.TempDir(), "rules.txt")
	for _, text := range []string{"proxy", "allow a.test", "abroad 45102", "abroad ASx", "tencent-holder x", "tencent 1.1.1.1"} {
		if err := os.WriteFile(path, []byte(text+"\n"), 0o600); err != nil {
			t.Fatal(err)
		}
		if _, err := readLocalRules(path); err == nil {
			t.Errorf("%q was accepted", text)
		}
	}
}

func TestSourceKeepsItsNotes(t *testing.T) {
	path := filepath.Join(t.TempDir(), "SOURCE")
	if err := os.WriteFile(path, []byte("# note\nkey old\n\nother x\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	source, err := readSource(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := settlePin(source, "key", "new", false); err == nil {
		t.Error("another sum passed for the pinned one")
	}
	if err := settlePin(source, "key", "new", true); err != nil {
		t.Fatal(err)
	}
	if got := source.text(); got != "# note\nkey new\n\nother x\n" {
		t.Errorf("the file became %q", got)
	}
}

// The committed files must come from the committed rules, whatever the sources say.
func TestCommittedFilesHoldTheRules(t *testing.T) {
	root, err := findRoot()
	if err != nil {
		t.Fatal(err)
	}
	dir := filepath.Join(root, "core", "geodata")
	local, err := readLocalRules(filepath.Join(dir, "rules.txt"))
	if err != nil {
		t.Fatal(err)
	}
	packed, err := os.ReadFile(filepath.Join(dir, "cn_domain.mrs"))
	if err != nil {
		t.Fatal(err)
	}
	_, _, note, body, err := unpack(packed)
	if err != nil {
		t.Fatal(err)
	}
	license, err := os.ReadFile(filepath.Join(dir, "LICENSE-domain-list-community.txt"))
	if err != nil {
		t.Fatal(err)
	}
	if !strings.HasSuffix(note, string(license)) || len(license) == 0 {
		t.Error("cn_domain.mrs does not carry the license of the site lists")
	}
	sites := siteSetOf{}
	for _, name := range readTrie(t, body) {
		if parent, below := strings.CutPrefix(name, "+."); below {
			sites[parent] = true
		} else if _, seen := sites[name]; !seen {
			sites[name] = false
		}
	}
	for _, name := range local.proxySites {
		if sites.has(name) {
			t.Errorf("rules.txt keeps %s off the direct route, cn_domain.mrs does not", name)
		}
	}
	for _, name := range local.directSites {
		if !sites.has("www." + name) {
			t.Errorf("rules.txt sends %s direct, cn_domain.mrs does not", name)
		}
	}
}
