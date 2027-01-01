// Command chinadata builds the sets China-direct routing matches: core/geodata/cn_domain.mrs and cn_ip.mrs, and the
// list of Tencent's addresses outside the mainland. core/geodata/SOURCE pins what they are built from.
package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"flag"
	"fmt"
	"io"
	"maps"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"time"
)

const (
	sitesURL     = "https://codeload.github.com/v2fly/domain-list-community/tar.gz/%s"
	addressesURL = "https://ftp.apnic.net/apnic/stats/apnic/%s/delegated-apnic-extended-%s.gz"
)

func main() {
	commit := flag.String("sites", "", "pin the site lists to this commit of v2fly/domain-list-community")
	date := flag.String("addresses", "", "pin APNIC's table to this day, as YYYYMMDD; a past year or an archived day")
	table := flag.String("survey", "", "rewrite routes.txt from this ip2asn-combined.tsv.gz of iptoasn.com")
	check := flag.Bool("check", false, "write nothing and fail if the committed files differ")
	flag.Parse()
	if *check && *commit+*date+*table != "" {
		fmt.Fprintln(os.Stderr, "chinadata: -check takes no other flag")
		os.Exit(2)
	}
	if err := run(*commit, *date, *table, *check); err != nil {
		fmt.Fprintln(os.Stderr, "chinadata:", err)
		os.Exit(1)
	}
}

func run(commit, date, table string, check bool) error {
	root, err := findRoot()
	if err != nil {
		return err
	}
	dir := filepath.Join(root, "core", "geodata")
	source, err := readSource(filepath.Join(dir, "SOURCE"))
	if err != nil {
		return err
	}
	local, err := readLocalRules(filepath.Join(dir, "rules.txt"))
	if err != nil {
		return err
	}
	lists, blocks, err := readInputs(filepath.Join(root, "build", "chinadata"), source, commit, date)
	if err != nil {
		return err
	}
	if table != "" {
		if err := runSurvey(filepath.Join(dir, "routes.txt"), table, source, blocks, local); err != nil {
			return err
		}
	}
	routes, err := readRouteNotes(filepath.Join(dir, "routes.txt"))
	if err != nil {
		return err
	}
	files, figures, err := build(lists, blocks, routes, local)
	if err != nil {
		return err
	}
	for _, name := range []string{"cn_domain.mrs", "cn_ip.mrs"} {
		sum := sha256.Sum256(files["core/geodata/"+name])
		source.set(name, hex.EncodeToString(sum[:]))
	}
	files["core/geodata/SOURCE"] = []byte(source.text())
	if err := settle(root, files, check); err != nil {
		return err
	}
	fmt.Print(figures)
	return nil
}

func findRoot() (string, error) {
	dir, err := os.Getwd()
	if err != nil {
		return "", err
	}
	for {
		if _, err := os.Stat(filepath.Join(dir, "core", "geodata", "SOURCE")); err == nil {
			return dir, nil
		}
		parent := filepath.Dir(dir)
		if parent == dir {
			return "", errors.New("run it inside the repository")
		}
		dir = parent
	}
}

func settle(root string, files map[string][]byte, check bool) error {
	var stale []string
	for _, name := range slices.Sorted(maps.Keys(files)) {
		data := files[name]
		path := filepath.Join(root, filepath.FromSlash(name))
		if old, err := os.ReadFile(path); err == nil && bytes.Equal(old, data) {
			continue
		}
		stale = append(stale, name)
		if check {
			continue
		}
		if err := os.WriteFile(path, data, 0o644); err != nil {
			return err
		}
	}
	if len(stale) == 0 {
		fmt.Println("everything is up to date")
		return nil
	}
	if check {
		return fmt.Errorf("the sources now give another %s", strings.Join(stale, ", "))
	}
	fmt.Println("wrote", strings.Join(stale, ", "))
	return nil
}

func readInputs(cache string, source *sourceFile, commit, date string) (*siteLists, []block, error) {
	if commit != "" {
		source.set("sites-commit", commit)
	}
	if date != "" {
		source.set("addresses-date", date)
	}
	commitPin, err := source.get("sites-commit")
	if err != nil {
		return nil, nil, err
	}
	datePin, err := source.get("addresses-date")
	if err != nil {
		return nil, nil, err
	}
	if _, err := time.Parse("20060102", datePin); err != nil {
		return nil, nil, err
	}
	var lists *siteLists
	var blocks []block
	var sitesErr, blocksErr error
	var both sync.WaitGroup
	both.Go(func() {
		archive, err := fetch(cache, "sites-"+commitPin+".tar.gz", fmt.Sprintf(sitesURL, commitPin))
		if err == nil {
			lists, err = readSiteLists(archive)
		}
		sitesErr = err
	})
	var tableSum string
	both.Go(func() {
		packed, err := fetch(cache, "apnic-"+datePin+".gz", fmt.Sprintf(addressesURL, datePin[:4], datePin))
		var table []byte
		if err == nil {
			table, tableSum, err = gunzip(packed)
		}
		if err == nil {
			blocks, err = readBlocks(table)
		}
		blocksErr = err
	})
	both.Wait()
	if err := errors.Join(sitesErr, blocksErr); err != nil {
		return nil, nil, err
	}
	return lists, blocks, errors.Join(
		settlePin(source, "sites-sha256", lists.digest, commit != ""),
		settlePin(source, "addresses-sha256", tableSum, date != ""),
	)
}

func settlePin(source *sourceFile, key, sum string, renew bool) error {
	if renew {
		source.set(key, sum)
		return nil
	}
	pinned, err := source.get(key)
	if err != nil {
		return err
	}
	if pinned != sum {
		return fmt.Errorf("%s is pinned to %s, the copy in build/chinadata has %s", key, pinned, sum)
	}
	return nil
}

func fetch(cache, name, url string) ([]byte, error) {
	path := filepath.Join(cache, name)
	if data, err := os.ReadFile(path); err == nil {
		return data, nil
	}
	data, err := download(url)
	for range 2 {
		if err == nil {
			break
		}
		time.Sleep(time.Second)
		data, err = download(url)
	}
	if err != nil {
		return nil, err
	}
	if err := os.MkdirAll(cache, 0o755); err != nil {
		return nil, err
	}
	return data, os.WriteFile(path, data, 0o644)
}

func download(url string) ([]byte, error) {
	client := &http.Client{Timeout: 5 * time.Minute}
	response, err := client.Get(url)
	if err != nil {
		return nil, err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("%s: %s", url, response.Status)
	}
	data, err := io.ReadAll(response.Body)
	if err != nil {
		return nil, fmt.Errorf("%s: %w", url, err)
	}
	return data, nil
}

func runSurvey(path, table string, source *sourceFile, blocks []block, local *localRules) error {
	packed, err := os.ReadFile(table)
	if err != nil {
		return err
	}
	data, sum, err := gunzip(packed)
	if err != nil {
		return err
	}
	rows, err := readCarried(data)
	if err != nil {
		return err
	}
	day := "unknown"
	if stamp := leUint32(packed[4:8]); stamp != 0 {
		day = time.Unix(int64(stamp), 0).UTC().Format(time.DateOnly)
	}
	source.set("networks-date", day)
	source.set("networks-sha256", sum)
	routes, err := survey(blocks, rows, local)
	if err != nil {
		return err
	}
	return routes.write(path, routesHead)
}

func leUint32(b []byte) uint32 {
	return uint32(b[0]) | uint32(b[1])<<8 | uint32(b[2])<<16 | uint32(b[3])<<24
}

const routesHead = `# Written by tool/chinadata -survey from the IPtoASN table SOURCE names. Do not edit by hand.
# abroad: registered in the mainland, but carried by another network elsewhere.
# mainland: registered elsewhere, but carried by a mainland network.
# tencent: registered to Tencent elsewhere, and carried by its own network.
`

func build(lists *siteLists, blocks []block, routes *routeNotes, local *localRules) (map[string][]byte, string, error) {
	sites, skipped, stuck, err := mainlandSites(lists, local)
	if err != nil {
		return nil, "", err
	}
	mainland := mainlandAddresses(blocks, routes, local)
	tencent := tencentAddresses(routes, local)
	siteFile, err := packSites(sites, sitesNote+"\n\n"+lists.license)
	if err != nil {
		return nil, "", err
	}
	addressFile, err := packAddresses(mainland, addressesNote)
	if err != nil {
		return nil, "", err
	}
	figures := fmt.Sprintf(`%d sites, %d address ranges (%d IPv4 addresses), %d Tencent prefixes
%d patterns a rule set cannot carry: %s
%d sites the lists call foreign stay under a direct parent
`, len(sites), len(mainland), mainland.countIPv4(), len(tencent.prefixes()), len(skipped), strings.Join(skipped, " "), len(stuck))
	return map[string][]byte{
		"core/geodata/cn_domain.mrs":                     siteFile,
		"core/geodata/cn_ip.mrs":                         addressFile,
		"core/geodata/LICENSE-domain-list-community.txt": []byte(lists.license),
		"core/tencent_abroad.go":                         tencentGo(tencent),
		"lib/core/concord/tencent_abroad.dart":           tencentDart(tencent),
	}, figures, nil
}

const (
	sitesNote     = "Sites in mainland China, from https://github.com/v2fly/domain-list-community and Myntra's own rules."
	addressesNote = "Addresses in mainland China, from APNIC's delegated-apnic-extended and IPtoASN (PDDL v1.0)."
	generatedNote = "// Code generated by tool/chinadata from core/geodata/routes.txt and rules.txt. DO NOT EDIT.\n\n"
)

func tencentGo(s spans) []byte {
	var out bytes.Buffer
	out.WriteString(generatedNote + "package core\n\nvar tencentAbroadPrefixes = []string{\n")
	for _, prefix := range s.prefixes() {
		fmt.Fprintf(&out, "\t%q,\n", prefix)
	}
	out.WriteString("}\n")
	return out.Bytes()
}

func tencentDart(s spans) []byte {
	var out bytes.Buffer
	out.WriteString(generatedNote + "const tencentAbroadPrefixes = <String>[\n")
	for _, prefix := range s.prefixes() {
		fmt.Fprintf(&out, "  '%s',\n", prefix)
	}
	out.WriteString("];\n")
	return out.Bytes()
}
