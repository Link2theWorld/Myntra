package killswitch

import (
	"errors"
	"fmt"
	"net"
	"os"
	"unsafe"

	"github.com/tailscale/wf"
	"golang.org/x/sys/windows"
)

// Fixed IDs let a later core find and replace filters an earlier one left.
var (
	providerID = wf.ProviderID(windows.GUID{Data1: 0x6d796e74, Data2: 0x7261, Data3: 0x0001, Data4: [8]byte{0x6b, 0x69, 0x6c, 0x6c, 0x73, 0x77, 0x69, 0x74}})
	sublayerID = wf.SublayerID(windows.GUID{Data1: 0x6d796e74, Data2: 0x7261, Data3: 0x0002, Data4: [8]byte{0x6b, 0x69, 0x6c, 0x6c, 0x73, 0x77, 0x69, 0x74}})
)

const (
	weightOwn   = 15
	weightDNS   = 13
	weightKnown = 12
	weightBlock = 0
)

var (
	iphlpapi                    = windows.NewLazySystemDLL("iphlpapi.dll")
	convertInterfaceIndexToLuid = iphlpapi.NewProc("ConvertInterfaceIndexToLuid")
)

func interfaceLUID(index int) (uint64, error) {
	var luid uint64
	ret, _, _ := convertInterfaceIndexToLuid.Call(uintptr(uint32(index)), uintptr(unsafe.Pointer(&luid)))
	if ret != 0 {
		return 0, fmt.Errorf("ConvertInterfaceIndexToLuid: %w", windows.Errno(ret))
	}
	return luid, nil
}

// Not dynamic, so the filters outlive the core; the persistent ones outlive a restart.
func openSession() (*wf.Session, error) {
	return wf.New(&wf.Options{Name: "Myntra kill switch", Dynamic: false})
}

func release() error {
	session, err := openSession()
	if err != nil {
		return err
	}
	defer session.Close()
	return clear(session)
}

func clear(session *wf.Session) error {
	rules, err := session.Rules()
	if err != nil {
		return err
	}
	for _, rule := range rules {
		if rule.Sublayer == sublayerID {
			if err := session.DeleteRule(rule.ID); err != nil {
				return err
			}
		}
	}
	if err := session.DeleteSublayer(sublayerID); err != nil && !errors.Is(err, windows.Errno(0x80320007)) {
		return err
	}
	if err := session.DeleteProvider(providerID); err != nil && !errors.Is(err, windows.Errno(0x80320005)) {
		return err
	}
	return nil
}

func engage(tun *net.Interface) error {
	return install(tun, false)
}

func open() error {
	return install(nil, true)
}

func install(tun *net.Interface, open bool) error {
	var luid uint64
	if tun != nil {
		var err error
		if luid, err = interfaceLUID(tun.Index); err != nil {
			return err
		}
	}
	exe, err := os.Executable()
	if err != nil {
		return err
	}
	appID, err := wf.AppID(exe)
	if err != nil {
		return fmt.Errorf("app id of %s: %w", exe, err)
	}

	session, err := openSession()
	if err != nil {
		return err
	}
	defer session.Close()
	if err := clear(session); err != nil {
		return err
	}
	if err := session.AddProvider(&wf.Provider{ID: providerID, Name: "Myntra", Persistent: true}); err != nil {
		return err
	}
	if err := session.AddSublayer(&wf.Sublayer{ID: sublayerID, Name: "Myntra kill switch", Provider: providerID, Weight: 0xFFFF, Persistent: true}); err != nil {
		return err
	}
	f := filters{session: session}
	f.add("core", weightOwn, wf.ActionPermit, both, match(wf.FieldALEAppID, appID))
	if tun != nil {
		f.addUntilRestart("tun", weightOwn, wf.ActionPermit, both, match(wf.FieldIPLocalInterface, luid))
	}
	if open {
		f.addUntilRestart("open", weightOwn, wf.ActionPermit, both)
	}
	f.add("loopback", weightOwn, wf.ActionPermit, both, &wf.Match{Field: wf.FieldFlags, Op: wf.MatchTypeFlagsAllSet, Value: wf.ConditionFlagIsLoopback})
	f.add("dns outside the tun", weightDNS, wf.ActionBlock, both, match(wf.FieldIPRemotePort, uint16(53)))
	f.add("dhcp", weightKnown, wf.ActionPermit, v4,
		match(wf.FieldIPProtocol, wf.IPProtoUDP), match(wf.FieldIPLocalPort, uint16(68)), match(wf.FieldIPRemotePort, uint16(67)))
	f.add("dhcpv6", weightKnown, wf.ActionPermit, v6,
		match(wf.FieldIPProtocol, wf.IPProtoUDP), match(wf.FieldIPLocalPort, uint16(546)), match(wf.FieldIPRemotePort, uint16(547)))
	for _, icmpType := range []uint16{133, 135, 136} {
		// WFP carries the ICMP type in the local port field.
		f.add(fmt.Sprintf("ndp %d", icmpType), weightKnown, wf.ActionPermit, v6,
			match(wf.FieldIPProtocol, wf.IPProtoICMPV6), match(wf.FieldIPLocalPort, icmpType))
	}
	for _, prefix := range LocalPrefixes {
		family := v4
		if prefix.Addr().Is6() {
			family = v6
		}
		f.add("local "+prefix.String(), weightKnown, wf.ActionPermit, family, match(wf.FieldIPRemoteAddress, prefix))
	}
	f.add("everything else", weightBlock, wf.ActionBlock, both)
	if f.err != nil {
		_ = clear(session)
		return f.err
	}
	return nil
}

type family int

const (
	v4 family = iota
	v6
	both
)

func (f family) layers() []wf.LayerID {
	switch f {
	case v4:
		return []wf.LayerID{wf.LayerALEAuthConnectV4}
	case v6:
		return []wf.LayerID{wf.LayerALEAuthConnectV6}
	}
	return []wf.LayerID{wf.LayerALEAuthConnectV4, wf.LayerALEAuthConnectV6}
}

func match(field wf.FieldID, value any) *wf.Match {
	return &wf.Match{Field: field, Op: wf.MatchTypeEqual, Value: value}
}

type filters struct {
	session *wf.Session
	err     error
}

func (f *filters) add(name string, weight uint64, action wf.Action, fam family, conditions ...*wf.Match) {
	f.addRule(name, weight, action, fam, true, conditions)
}

func (f *filters) addUntilRestart(name string, weight uint64, action wf.Action, fam family, conditions ...*wf.Match) {
	f.addRule(name, weight, action, fam, false, conditions)
}

func (f *filters) addRule(name string, weight uint64, action wf.Action, fam family, persistent bool, conditions []*wf.Match) {
	if f.err != nil {
		return
	}
	for _, layer := range fam.layers() {
		guid, err := windows.GenerateGUID()
		if err != nil {
			f.err = err
			return
		}
		rule := &wf.Rule{
			ID:         wf.RuleID(guid),
			Name:       "Myntra: " + name,
			Layer:      layer,
			Sublayer:   sublayerID,
			Provider:   providerID,
			Weight:     weight,
			Conditions: conditions,
			Action:     action,
			Persistent: persistent,
		}
		if err := f.session.AddRule(rule); err != nil {
			f.err = fmt.Errorf("add %s: %w", name, err)
			return
		}
	}
}
