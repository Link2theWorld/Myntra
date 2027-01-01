package main

import (
	"encoding/binary"
	"math/bits"
	"net/netip"
	"slices"
)

// address is an IPv6 address, or an IPv4 one in its ::ffff:0:0/96 form, so both families sort and merge as one line.
type address struct{ hi, lo uint64 }

const mappedIPv4 = 0xffff << 32

func toAddress(ip netip.Addr) address {
	b := ip.As16()
	return address{binary.BigEndian.Uint64(b[:8]), binary.BigEndian.Uint64(b[8:])}
}

func (a address) bytes() (b [16]byte) {
	binary.BigEndian.PutUint64(b[:8], a.hi)
	binary.BigEndian.PutUint64(b[8:], a.lo)
	return b
}

func (a address) compare(b address) int {
	switch {
	case a == b:
		return 0
	case a.hi < b.hi || a.hi == b.hi && a.lo < b.lo:
		return -1
	default:
		return 1
	}
}

func (a address) plus(b address) address {
	lo, carry := bits.Add64(a.lo, b.lo, 0)
	return address{a.hi + b.hi + carry, lo}
}

func (a address) minus(b address) address {
	lo, borrow := bits.Sub64(a.lo, b.lo, 0)
	return address{a.hi - b.hi - borrow, lo}
}

func (a address) isIPv4() bool { return a.hi == 0 && a.lo>>32 == 0xffff }

func (a address) trailingZeros() int {
	if a.lo != 0 {
		return bits.TrailingZeros64(a.lo)
	}
	return 64 + bits.TrailingZeros64(a.hi)
}

func (a address) length() int {
	if a.hi != 0 {
		return 64 + bits.Len64(a.hi)
	}
	return bits.Len64(a.lo)
}

// powerOfTwo is the number of addresses in a block whose last n bits are free.
func powerOfTwo(n int) address {
	if n >= 64 {
		return address{1 << (n - 64), 0}
	}
	return address{0, 1 << n}
}

var one = address{0, 1}

type span struct{ from, to address }

func prefixSpan(p netip.Prefix) span {
	free := p.Addr().BitLen() - p.Bits()
	from := toAddress(p.Masked().Addr())
	return span{from, from.plus(powerOfTwo(free).minus(one))}
}

type spans []span

func (s spans) union() spans {
	sorted := slices.Clone(s)
	slices.SortFunc(sorted, func(a, b span) int { return a.from.compare(b.from) })
	merged := sorted[:0]
	for _, next := range sorted {
		if n := len(merged); n > 0 && next.from.compare(merged[n-1].to.plus(one)) <= 0 {
			if next.to.compare(merged[n-1].to) > 0 {
				merged[n-1].to = next.to
			}
			continue
		}
		merged = append(merged, next)
	}
	return merged
}

// without takes other out of s; both must be sorted and disjoint, as union leaves them.
func (s spans) without(other spans) spans {
	var left spans
	first := 0
	for _, whole := range s {
		for first < len(other) && other[first].to.compare(whole.from) < 0 {
			first++
		}
		from, open := whole.from, true
		for i := first; i < len(other) && other[i].from.compare(whole.to) <= 0; i++ {
			if other[i].from.compare(from) > 0 {
				left = append(left, span{from, other[i].from.minus(one)})
			}
			if other[i].to.compare(whole.to) >= 0 {
				open = false
				break
			}
			from = other[i].to.plus(one)
		}
		if open {
			left = append(left, span{from, whole.to})
		}
	}
	return left
}

func (s spans) prefixes() []netip.Prefix {
	var out []netip.Prefix
	for _, whole := range s {
		for at := whole.from; at.compare(whole.to) <= 0; {
			free := min(at.trailingZeros(), whole.to.minus(at).plus(one).length()-1)
			ip := netip.AddrFrom16(at.bytes()).Unmap()
			out = append(out, netip.PrefixFrom(ip, ip.BitLen()-free))
			next := at.plus(powerOfTwo(free))
			if next.compare(at) <= 0 {
				break
			}
			at = next
		}
	}
	return out
}

func (s spans) countIPv4() (n uint64) {
	for _, whole := range s {
		if whole.from.isIPv4() {
			n += whole.to.lo - whole.from.lo + 1
		}
	}
	return n
}
