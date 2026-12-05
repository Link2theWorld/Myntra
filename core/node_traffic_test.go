package core

import (
	"encoding/base64"
	"testing"
	"time"

	"github.com/metacubex/mihomo/adapter"
)

func TestNodeTrafficCountsEachByteOnceEvenWhenAReportIsDropped(t *testing.T) {
	tracker := newPipeTracker(t)
	ledger := nodeTrafficLedger{pending: map[string]nodeTrafficCount{}}
	watch := requestTrafficWatch{requests: map[string]*watchedRequest{}, nodes: &ledger}
	watch.add(tracker)
	isOpen := func(string) bool { return true }

	if _, err := tracker.Write([]byte("hello")); err != nil {
		t.Fatalf("write: %v", err)
	}
	watch.collect(isOpen, func([]RequestTraffic) bool { return false })
	if _, err := tracker.Write([]byte("bye")); err != nil {
		t.Fatalf("write: %v", err)
	}
	collectDelivered(&watch, isOpen)

	node := tracker.Info().Chain[0]
	traffic := ledger.drain(time.Now())
	if got := traffic[node]; got.Upload != 8 || got.Up != 3 {
		t.Fatalf("node traffic: %+v", traffic)
	}
	if got := ledger.drain(time.Now())[node]; got.Upload != 0 || got.Up != 3 {
		t.Fatalf("a second read: %+v", got)
	}
}

func TestNodeTrafficDropsRatesOnceTheWatchStopsTicking(t *testing.T) {
	ledger := nodeTrafficLedger{pending: map[string]nodeTrafficCount{}}
	at := time.Now()
	ledger.record(map[string]nodeTrafficCount{"hk": {upload: 4, download: 9}}, at)

	traffic := ledger.drain(at.Add(3 * requestTrafficInterval))
	if got := traffic["hk"]; got.Up != 0 || got.Down != 0 || got.Download != 9 {
		t.Fatalf("stale rates: %+v", got)
	}
}

func TestProxyViewMarksRealityNodes(t *testing.T) {
	vless := func(withReality bool) map[string]any {
		mapping := map[string]any{
			"name":   "node",
			"type":   "vless",
			"server": "127.0.0.1",
			"port":   443,
			"uuid":   "b831381d-6324-4d53-ad4f-8cda48b30811",
			"tls":    true,
		}
		if withReality {
			mapping["reality-opts"] = map[string]any{
				"public-key": base64.RawURLEncoding.EncodeToString(make([]byte, 32)),
			}
		}
		return mapping
	}
	for _, withReality := range []bool{true, false} {
		proxy, err := adapter.ParseProxy(vless(withReality))
		if err != nil {
			t.Fatalf("parse: %v", err)
		}
		if got := proxyView(proxy).(nodeView).Reality; got != withReality {
			t.Fatalf("reality-opts %v: view reports %v", withReality, got)
		}
	}
}
