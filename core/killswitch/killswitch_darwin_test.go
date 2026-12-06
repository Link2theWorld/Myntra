package killswitch

import (
	"encoding/xml"
	"net/netip"
	"os/exec"
	"strings"
	"testing"
)

func TestLaunchDaemonCarriesTheScriptVerbatim(t *testing.T) {
	script := "[ -e '/Applications/My & <App>.app/core' ] || exit 0\n/sbin/pfctl -E -f /etc/pf.conf\n"
	var plist struct {
		Strings []string `xml:"dict>array>string"`
	}
	if err := xml.Unmarshal([]byte(launchDaemon(script)), &plist); err != nil {
		t.Fatal(err)
	}
	want := []string{"/bin/sh", "-c", script}
	if strings.Join(plist.Strings, "|") != strings.Join(want, "|") {
		t.Fatalf("arguments %q, want %q", plist.Strings, want)
	}
}

func TestShellQuoteSurvivesTheShell(t *testing.T) {
	for _, path := range []string{"/Applications/Myntra.app", "/Users/a b/it's here", "$(touch x)`id`"} {
		out, err := exec.Command("/bin/sh", "-c", "printf %s "+shellQuote(path)).Output()
		if err != nil {
			t.Fatal(err)
		}
		if string(out) != path {
			t.Fatalf("got %q, want %q", out, path)
		}
	}
}

func TestBootRulesBlockWithoutATun(t *testing.T) {
	block := rules(nil, nil, true)
	if strings.Contains(block, "pass out quick on utun") || !strings.HasSuffix(block, "block return out quick all\n") {
		t.Fatalf("boot rules do not end in a block:\n%s", block)
	}
}

func TestRulesPassDHCPOnlyToLocalServers(t *testing.T) {
	block := rules(nil, nil, true)
	if strings.Contains(block, "to any port 67") || strings.Contains(block, "to any port 547") {
		t.Fatalf("DHCP passes to any address:\n%s", block)
	}
	if !strings.Contains(block, "from any port 68 to 255.255.255.255/32 port 67\n") {
		t.Fatalf("DHCP broadcast missing:\n%s", block)
	}
}

func TestRulesPassOnlyTheAllowedLAN(t *testing.T) {
	block := rules(nil, []netip.Prefix{netip.MustParsePrefix("192.168.1.10/32")}, true)
	if !strings.Contains(block, "pass out quick to 192.168.1.10/32\n") {
		t.Fatalf("allowed LAN host missing:\n%s", block)
	}
	for _, prefix := range LocalPrefixes {
		if strings.Contains(block, "pass out quick to "+prefix.String()+"\n") {
			t.Fatalf("%s passes without being allowed:\n%s", prefix, block)
		}
	}
}

func TestTheHoldLetsNoRootProcessThrough(t *testing.T) {
	if hold := rules(nil, nil, false); strings.Contains(hold, "user root") {
		t.Fatalf("the hold passes root:\n%s", hold)
	}
	if running := rules(nil, nil, true); !strings.Contains(running, "pass out quick proto { tcp udp } user root\n") {
		t.Fatalf("a running block leaves the Core no way out:\n%s", running)
	}
}

// Strict mode and the boot guard keep their files under these directories.
func TestApplicationSupportIsRootOnly(t *testing.T) {
	if err := rootOnly("/Library/Application Support"); err != nil {
		t.Fatal(err)
	}
}
