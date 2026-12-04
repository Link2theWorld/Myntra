package killswitch

import (
	"bytes"
	"fmt"
	"net"
	"os"
	"os/exec"
	"regexp"
	"strings"
)

// The stock /etc/pf.conf evaluates every anchor under com.apple, so the rules
// need no change to the main ruleset.
const (
	anchor    = "com.apple/250.MyntraKillSwitch"
	tokenFile = "/var/run/myntra-killswitch.token"
)

var tokenPattern = regexp.MustCompile(`(?m)^Token\s*:\s*(\d+)`)

func pfctl(stdin string, args ...string) (string, error) {
	cmd := exec.Command("/sbin/pfctl", args...)
	if stdin != "" {
		cmd.Stdin = strings.NewReader(stdin)
	}
	var out bytes.Buffer
	cmd.Stdout = &out
	cmd.Stderr = &out
	err := cmd.Run()
	if err != nil {
		return out.String(), fmt.Errorf("pfctl %s: %w: %s", strings.Join(args, " "), err, out.String())
	}
	return out.String(), nil
}

// The core runs setuid root, which is what lets its own sockets pass; an agent
// running as the user does not.
func rules(tun *net.Interface) string {
	var b strings.Builder
	fmt.Fprintf(&b, "pass quick on lo0 all\n")
	if tun != nil {
		fmt.Fprintf(&b, "pass out quick on %s all\n", tun.Name)
	}
	fmt.Fprintf(&b, "pass out quick proto { tcp udp } user root\n")
	fmt.Fprintf(&b, "pass out quick inet proto udp from any port 68 to any port 67\n")
	fmt.Fprintf(&b, "pass out quick inet6 proto udp from any port 546 to any port 547\n")
	fmt.Fprintf(&b, "pass out quick inet6 proto icmp6 icmp6-type { 133, 135, 136 }\n")
	fmt.Fprintf(&b, "block return out quick proto { tcp udp } to any port 53\n")
	for _, prefix := range LocalPrefixes {
		fmt.Fprintf(&b, "pass out quick to %s\n", prefix)
	}
	fmt.Fprintf(&b, "block return out quick all\n")
	return b.String()
}

func engage(tun *net.Interface) error {
	if _, err := pfctl(rules(tun), "-a", anchor, "-f", "-"); err != nil {
		return err
	}
	if _, err := os.Stat(tokenFile); err == nil {
		return nil
	}
	out, err := pfctl("", "-E")
	if err != nil {
		return err
	}
	match := tokenPattern.FindStringSubmatch(out)
	if match == nil {
		return fmt.Errorf("pfctl -E gave no token: %s", out)
	}
	return os.WriteFile(tokenFile, []byte(match[1]), 0o600)
}

func release() error {
	if _, err := pfctl("", "-a", anchor, "-F", "all"); err != nil {
		return err
	}
	token, err := os.ReadFile(tokenFile)
	if err != nil {
		return nil
	}
	_ = os.Remove(tokenFile)
	_, err = pfctl("", "-X", strings.TrimSpace(string(token)))
	return err
}
