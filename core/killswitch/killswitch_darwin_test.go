package killswitch

import (
	"encoding/xml"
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
	block := rules(nil)
	if strings.Contains(block, "pass out quick on utun") || !strings.HasSuffix(block, "block return out quick all\n") {
		t.Fatalf("boot rules do not end in a block:\n%s", block)
	}
}
