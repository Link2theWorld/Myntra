package main

import (
	"archive/tar"
	"bytes"
	"compress/gzip"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"io"
	"path"
	"slices"
	"strings"
)

// siteSetOf maps a site to whether everything under it belongs to the set too.
type siteSetOf map[string]bool

// add keeps the set free of names an entry above them already covers; callers add shorter names first.
func (s siteSetOf) add(name string, below bool) {
	if !s.coversAbove(name) {
		s[name] = s[name] || below
	}
}

func (s siteSetOf) coversAbove(name string) bool {
	for rest := name; ; {
		if s[rest] {
			return true
		}
		_, after, found := strings.Cut(rest, ".")
		if !found {
			return false
		}
		rest = after
	}
}

func (s siteSetOf) has(name string) bool {
	_, listed := s[name]
	return listed || s.coversAbove(name)
}

type siteRule struct {
	kind, name string
	tags       []string
}

type siteLists struct {
	lists   map[string][]siteRule
	license string
	digest  string
}

// readSiteLists takes the data directory out of a source archive. The digest covers the files rather than the archive,
// since the host may compress the same commit differently another day.
func readSiteLists(archive []byte) (*siteLists, error) {
	unzip, err := gzip.NewReader(bytes.NewReader(archive))
	if err != nil {
		return nil, err
	}
	files := map[string][]byte{}
	for r := tar.NewReader(unzip); ; {
		entry, err := r.Next()
		if err == io.EOF {
			break
		}
		if err != nil {
			return nil, err
		}
		_, name, _ := strings.Cut(entry.Name, "/")
		if entry.Typeflag != tar.TypeReg || path.Dir(name) != "data" && name != "LICENSE" {
			continue
		}
		if files[name], err = io.ReadAll(r); err != nil {
			return nil, err
		}
	}
	names := make([]string, 0, len(files))
	for name := range files {
		names = append(names, name)
	}
	slices.Sort(names)
	sum := sha256.New()
	out := &siteLists{lists: map[string][]siteRule{}, license: string(files["LICENSE"])}
	for _, name := range names {
		fmt.Fprintf(sum, "%s %d\n", name, len(files[name]))
		sum.Write(files[name])
		if name != "LICENSE" {
			if err := out.parse(path.Base(name), string(files[name])); err != nil {
				return nil, err
			}
		}
	}
	out.digest = hex.EncodeToString(sum.Sum(nil))
	return out, nil
}

func (l *siteLists) parse(list, text string) error {
	for line := range strings.Lines(text) {
		line, _, _ = strings.Cut(line, "#")
		fields := strings.Fields(line)
		if len(fields) == 0 {
			continue
		}
		rule := siteRule{kind: "domain", name: fields[0]}
		if kind, name, found := strings.Cut(fields[0], ":"); found {
			rule.kind, rule.name = kind, name
		}
		var also []string
		for _, field := range fields[1:] {
			switch field[0] {
			case '@':
				rule.tags = append(rule.tags, field[1:])
			case '&':
				also = append(also, strings.ToLower(field[1:]))
			default:
				return fmt.Errorf("%s: cannot read %q", list, strings.TrimSpace(line))
			}
		}
		for _, name := range append(also, list) {
			l.lists[name] = append(l.lists[name], rule)
		}
	}
	return nil
}

// flatten follows the includes of a list. An include may ask for a tag, or with a minus refuse one.
func (l *siteLists) flatten(list string, trail ...string) ([]siteRule, error) {
	if slices.Contains(trail, list) {
		return nil, fmt.Errorf("%s includes itself through %v", list, trail)
	}
	rules, found := l.lists[list]
	if !found {
		return nil, fmt.Errorf("there is no list %q", list)
	}
	var out []siteRule
	for _, rule := range rules {
		if rule.kind != "include" {
			out = append(out, rule)
			continue
		}
		included, err := l.flatten(rule.name, append(trail, list)...)
		if err != nil {
			return nil, err
		}
		for _, one := range included {
			if wanted(one.tags, rule.tags) {
				out = append(out, one)
			}
		}
	}
	return out, nil
}

func wanted(tags, filter []string) bool {
	for _, tag := range filter {
		refused := strings.HasPrefix(tag, "-")
		if slices.Contains(tags, strings.TrimPrefix(tag, "-")) == refused {
			return false
		}
	}
	return true
}

const abroadTag = "!cn"

// mainlandSites is the cn list after the local rules. skipped holds the patterns a rule set cannot carry, and stuck the
// sites the lists call foreign under a parent that goes direct as a whole.
func mainlandSites(l *siteLists, local *localRules) (sites siteSetOf, skipped, stuck []string, err error) {
	rules, err := l.flatten("cn")
	if err != nil {
		return nil, nil, nil, err
	}
	type entry struct {
		name  string
		below bool
	}
	var entries []entry
	for _, rule := range rules {
		name := strings.ToLower(rule.name)
		switch {
		case slices.Contains(rule.tags, abroadTag) || under(name, local.proxySites):
		case rule.kind == "domain" || rule.kind == "full":
			entries = append(entries, entry{name, rule.kind == "domain"})
		default:
			skipped = append(skipped, rule.kind+":"+rule.name)
		}
	}
	for _, name := range local.directSites {
		entries = append(entries, entry{name, true})
	}
	slices.SortFunc(entries, func(a, b entry) int {
		if d := strings.Count(a.name, ".") - strings.Count(b.name, "."); d != 0 {
			return d
		}
		return strings.Compare(a.name, b.name)
	})
	sites = siteSetOf{}
	for _, one := range entries {
		if strings.Trim(one.name, "abcdefghijklmnopqrstuvwxyz0123456789-.") != "" || one.name == "" {
			return nil, nil, nil, fmt.Errorf("%q is not a host name", one.name)
		}
		sites.add(one.name, one.below)
	}
	for _, name := range local.proxySites {
		if sites.has(name) {
			return nil, nil, nil, fmt.Errorf("%s has to go through the proxy, but a site above it goes direct", name)
		}
	}
	for _, rules := range l.lists {
		for _, rule := range rules {
			if slices.Contains(rule.tags, abroadTag) && rule.kind != "include" && sites.has(rule.name) {
				stuck = append(stuck, rule.name)
			}
		}
	}
	slices.Sort(stuck)
	return sites, skipped, slices.Compact(stuck), nil
}

func under(name string, parents []string) bool {
	return slices.ContainsFunc(parents, func(parent string) bool {
		return name == parent || strings.HasSuffix(name, "."+parent)
	})
}
