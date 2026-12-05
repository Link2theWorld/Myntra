package core

import (
	"sync"
	"time"
)

type NodeTraffic struct {
	Up       int64 `json:"up"`
	Down     int64 `json:"down"`
	Upload   int64 `json:"upload"`
	Download int64 `json:"download"`
}

type nodeTrafficCount struct {
	upload, download int64
}

type nodeTrafficLedger struct {
	mu sync.Mutex
	// Bytes since the host last read them: one reader, so a read drains.
	pending map[string]nodeTrafficCount
	rates   map[string]nodeTrafficCount
	ratesAt time.Time
}

var currentNodeTraffic = nodeTrafficLedger{
	pending: map[string]nodeTrafficCount{},
}

func (l *nodeTrafficLedger) record(tick map[string]nodeTrafficCount, at time.Time) {
	l.mu.Lock()
	defer l.mu.Unlock()
	for node, count := range tick {
		total := l.pending[node]
		total.upload += count.upload
		total.download += count.download
		l.pending[node] = total
	}
	l.rates = tick
	l.ratesAt = at
}

func (l *nodeTrafficLedger) drain(now time.Time) map[string]NodeTraffic {
	l.mu.Lock()
	defer l.mu.Unlock()
	// The watch stops ticking once nothing is open, leaving its last rates behind.
	fresh := now.Sub(l.ratesAt) <= 2*requestTrafficInterval
	result := map[string]NodeTraffic{}
	for node, count := range l.pending {
		result[node] = NodeTraffic{Upload: count.upload, Download: count.download}
	}
	if fresh {
		for node, rate := range l.rates {
			traffic := result[node]
			traffic.Up, traffic.Down = rate.upload, rate.download
			result[node] = traffic
		}
	}
	clear(l.pending)
	return result
}

func handleGetNodeTraffic() map[string]NodeTraffic {
	return currentNodeTraffic.drain(time.Now())
}
