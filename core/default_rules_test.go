package core

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/metacubex/mihomo/config"
	"go.yaml.in/yaml/v3"
)

const defaultsDir = "../test/fixtures/defaults"

func readDefault(t *testing.T, name string) string {
	t.Helper()
	data, err := os.ReadFile(filepath.Join(defaultsDir, name))
	if err != nil {
		t.Fatalf("read %s: %v", name, err)
	}
	return string(data)
}

// defaultProfile answers the home directory and the base of a recorded profile.
func defaultProfile(t *testing.T, profile, mode string) (string, *SetupBase) {
	t.Helper()
	home := withEmptyHomeDir(t)
	base := &SetupBase{
		Path:    filepath.Join(home, "profile.yaml"),
		Overlay: strings.ReplaceAll(readDefault(t, "mobile/"+profile+"-"+mode+".yaml"), "/myntra/", home+"/"),
	}
	if err := os.WriteFile(base.Path, []byte(readDefault(t, "profiles/"+profile+".yaml")), 0o600); err != nil {
		t.Fatalf("write profile: %v", err)
	}
	return home, base
}

// The overlays are what the app builds for an install that never changed a
// setting; `UPDATE_DEFAULTS=1 go test -run Default .` records the answer again.
func TestDefaultInstallsGetTheRecordedRules(t *testing.T) {
	withLockdown(t)
	onPhone := lanRejected
	lanRejected = false
	t.Cleanup(func() { lanRejected = onPhone })

	for _, profile := range []string{"servers", "groups", "nested"} {
		for _, mode := range []string{"global", "rule"} {
			id := profile + "-" + mode + ".yaml"
			t.Run(id, func(t *testing.T) {
				home, base := defaultProfile(t, profile, mode)
				cfg, err := loadConfigWithBase(base, filepath.Join(home, "config.yaml"))
				if err != nil {
					t.Fatalf("loadConfigWithBase = %v", err)
				}
				document, err := mergeProfileBase(base)
				if err != nil {
					t.Fatalf("mergeProfileBase = %v", err)
				}
				raw := config.DefaultRawConfig()
				if err := document.Decode(raw); err != nil {
					t.Fatalf("decode = %v", err)
				}
				lockdownRaw(raw)

				answer, err := yaml.Marshal(map[string]any{
					"rules":           ruleStrings(cfg),
					"proxy-groups":    raw.ProxyGroup,
					"proxy-providers": raw.ProxyProvider,
					"dns":             raw.DNS,
				})
				if err != nil {
					t.Fatalf("marshal = %v", err)
				}
				got := strings.ReplaceAll(string(answer), home+"/", "/myntra/")

				name := "mobile-core/" + id
				if os.Getenv("UPDATE_DEFAULTS") != "" {
					path := filepath.Join(defaultsDir, name)
					if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
						t.Fatal(err)
					}
					if err := os.WriteFile(path, []byte(got), 0o644); err != nil {
						t.Fatal(err)
					}
				}
				if want := readDefault(t, name); got != want {
					t.Errorf("%s changed:\n%s\nwant\n%s", name, got, want)
				}
			})
		}
	}
}
