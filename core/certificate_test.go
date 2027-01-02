package core

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"

	mihomoHttp "github.com/metacubex/mihomo/component/http"
	"github.com/metacubex/mihomo/constant"
)

func fetchSelfSigned(t *testing.T) error {
	t.Helper()
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		_, _ = w.Write([]byte("ok"))
	}))
	t.Cleanup(server.Close)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	resp, err := mihomoHttp.HttpRequest(ctx, server.URL, http.MethodGet, nil, nil)
	if err != nil {
		return err
	}
	return resp.Body.Close()
}

func requireUntrusted(t *testing.T) {
	t.Helper()
	if err := fetchSelfSigned(t); err == nil || providerRequestFailureReason(err) != "tls" {
		t.Fatalf("error = %v, want a tls failure", err)
	}
}

func TestDownloadRejectsAnUntrustedCertificate(t *testing.T) {
	requireUntrusted(t)
}

// The Android service and the iPhone tunnel start from what an older app saved.
func TestNoSavedChoiceTurnsTheCertificateCheckOff(t *testing.T) {
	home := t.TempDir()
	previous := constant.Path.HomeDir()
	constant.SetHomeDir(home)
	t.Cleanup(func() { constant.SetHomeDir(previous) })
	withCurrentConfig(t, nil)
	keepTunnel(t)
	isInit.Store(true)
	t.Cleanup(func() { isInit.Store(false) })
	if err := os.WriteFile(filepath.Join(home, "config.yaml"), []byte("mode: global\n"), 0o600); err != nil {
		t.Fatal(err)
	}

	for _, call := range []MethodCall{
		{Method: configSetupMethod, Arguments: json.RawMessage(
			`{"selected-map":{},"options":{"test-url":"","skip-cert-verify":true}}`,
		)},
		{Method: configUpdateMethod, Arguments: json.RawMessage(
			`{"options":{"test-url":"","skip-cert-verify":true}}`,
		)},
	} {
		var answer MethodResponse
		if err := json.Unmarshal(handleMethodCall(&call), &answer); err != nil || answer.Error != nil {
			t.Fatalf("%s: answer = %+v, error = %v", call.Method, answer.Error, err)
		}
		requireUntrusted(t)
	}
}
