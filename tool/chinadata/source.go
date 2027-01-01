package main

import (
	"fmt"
	"os"
	"strings"
)

// sourceFile is core/geodata/SOURCE: notes for people and "key value" lines for this program, which only ever changes
// the values.
type sourceFile struct {
	path  string
	lines []string
}

func readSource(path string) (*sourceFile, error) {
	text, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	return &sourceFile{path, strings.Split(strings.TrimSuffix(string(text), "\n"), "\n")}, nil
}

func (s *sourceFile) find(key string) int {
	for i, line := range s.lines {
		if name, _, found := strings.Cut(line, " "); found && name == key {
			return i
		}
	}
	return -1
}

func (s *sourceFile) get(key string) (string, error) {
	at := s.find(key)
	if at < 0 {
		return "", fmt.Errorf("%s has no %q line", s.path, key)
	}
	return strings.TrimSpace(strings.TrimPrefix(s.lines[at], key)), nil
}

func (s *sourceFile) set(key, value string) {
	if at := s.find(key); at >= 0 {
		s.lines[at] = key + " " + value
	} else {
		s.lines = append(s.lines, key+" "+value)
	}
}

func (s *sourceFile) text() string { return strings.Join(s.lines, "\n") + "\n" }
