// Package naive is the NaiveProxy client on Chromium's own stack (cronet-go).
package naive

import (
	"github.com/metacubex/mihomo/adapter/outbound"
	"github.com/metacubex/mihomo/common/structure"
)

type Option struct {
	outbound.BasicOption
	Name                  string              `proxy:"name"`
	Server                string              `proxy:"server"`
	Port                  int                 `proxy:"port,omitempty"`
	Username              string              `proxy:"username,omitempty"`
	Password              string              `proxy:"password,omitempty"`
	SNI                   string              `proxy:"sni,omitempty"`
	CA                    string              `proxy:"ca,omitempty"`
	CAStr                 string              `proxy:"ca-str,omitempty"`
	ExtraHeaders          map[string]string   `proxy:"extra-headers,omitempty"`
	InsecureConcurrency   int                 `proxy:"insecure-concurrency,omitempty"`
	QUIC                  bool                `proxy:"quic,omitempty"`
	QUICCongestionControl string              `proxy:"quic-congestion-control,omitempty"`
	UDPOverTCP            bool                `proxy:"udp-over-tcp,omitempty"`
	ECHOpts               outbound.ECHOptions `proxy:"ech-opts,omitempty"`
}

func init() {
	outbound.RegisterExternal("naive", func(mapping map[string]any, basic outbound.BasicOption) (outbound.ProxyAdapter, error) {
		decoder := structure.NewDecoder(structure.Option{TagName: "proxy", WeaklyTypedInput: true, KeyReplacer: structure.DefaultKeyReplacer})
		option := &Option{BasicOption: basic}
		if err := decoder.Decode(mapping, option); err != nil {
			return nil, err
		}
		return newAdapter(*option)
	})
}
