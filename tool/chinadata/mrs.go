package main

import (
	"bytes"
	"encoding/binary"
	"fmt"
	"slices"

	"github.com/klauspost/compress/zstd"
)

const (
	siteSet    = 0
	addressSet = 1
)

// pack writes a rule set file: a Zstandard frame around a header, a note no reader looks at, and the body.
func pack(kind byte, entries int, note string, body []byte) ([]byte, error) {
	open := append([]byte("MRS\x01"), kind)
	open = binary.BigEndian.AppendUint64(open, uint64(entries))
	open = binary.BigEndian.AppendUint64(open, uint64(len(note)))
	open = append(open, note...)
	open = append(open, 1)
	open = append(open, body...)
	w, err := zstd.NewWriter(nil, zstd.WithEncoderLevel(zstd.SpeedBestCompression), zstd.WithEncoderConcurrency(1))
	if err != nil {
		return nil, err
	}
	defer w.Close()
	return w.EncodeAll(open, nil), nil
}

func packAddresses(s spans, note string) ([]byte, error) {
	body := binary.BigEndian.AppendUint64(nil, uint64(len(s)))
	for _, one := range s {
		from, to := one.from.bytes(), one.to.bytes()
		body = append(append(body, from[:]...), to[:]...)
	}
	return pack(addressSet, len(s), note, body)
}

type bitmap struct {
	words []uint64
	n     int
}

func (b *bitmap) add(on bool) {
	if b.n%64 == 0 {
		b.words = append(b.words, 0)
	}
	if on {
		b.words[b.n/64] |= 1 << (b.n % 64)
	}
	b.n++
}

func (b *bitmap) appendTo(out []byte) []byte {
	out = binary.BigEndian.AppendUint64(out, uint64(len(b.words)))
	for _, word := range b.words {
		out = binary.BigEndian.AppendUint64(out, word)
	}
	return out
}

func packSites(sites siteSetOf, note string) ([]byte, error) {
	var keys [][]byte
	for name, below := range sites {
		keys = append(keys, backwards(name))
		if below {
			keys = append(keys, backwards("+."+name))
		}
	}
	return pack(siteSet, len(sites), note, trie(keys))
}

func backwards(name string) []byte {
	b := []byte(name)
	slices.Reverse(b)
	return b
}

// trie lays the keys out breadth first: a bit per node for "a key ends here", a zero per child and a one after the
// last, and the letter that leads to each child.
func trie(keys [][]byte) []byte {
	slices.SortFunc(keys, bytes.Compare)
	var ends, shape bitmap
	var letters []byte
	for level, depth := [][][]byte{keys}, 0; len(level) > 0; depth++ {
		var below [][][]byte
		for _, group := range level {
			end := len(group) > 0 && len(group[0]) == depth
			if end {
				group = group[1:]
			}
			ends.add(end)
			for len(group) > 0 {
				letter := group[0][depth]
				size := 1
				for size < len(group) && group[size][depth] == letter {
					size++
				}
				letters = append(letters, letter)
				shape.add(false)
				below = append(below, group[:size])
				group = group[size:]
			}
			shape.add(true)
		}
		level = below
	}
	out := shape.appendTo(ends.appendTo(nil))
	out = binary.BigEndian.AppendUint64(out, uint64(len(letters)))
	return append(out, letters...)
}

func unpack(packed []byte) (kind byte, entries int, note string, body []byte, err error) {
	r, err := zstd.NewReader(nil)
	if err != nil {
		return 0, 0, "", nil, err
	}
	defer r.Close()
	open, err := r.DecodeAll(packed, nil)
	if err != nil {
		return 0, 0, "", nil, err
	}
	const head = 21
	if len(open) < head || string(open[:4]) != "MRS\x01" {
		return 0, 0, "", nil, fmt.Errorf("not a rule set file")
	}
	size := binary.BigEndian.Uint64(open[13:head])
	if size > uint64(len(open)-head-1) {
		return 0, 0, "", nil, fmt.Errorf("the note runs past the end")
	}
	rest := open[head:]
	return open[4], int(binary.BigEndian.Uint64(open[5:13])), string(rest[:size]), rest[size+1:], nil
}
