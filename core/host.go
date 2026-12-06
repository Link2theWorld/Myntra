//go:build windows || darwin

package core

import (
	"fmt"
	"os"
	"path/filepath"
)

func matchHost(path string) error {
	exe, err := os.Executable()
	if err != nil {
		return err
	}
	want := filepath.Join(filepath.Dir(exe), hostName)
	wantInfo, err := os.Stat(want)
	if err != nil {
		return err
	}
	gotInfo, err := os.Stat(path)
	if err != nil {
		return err
	}
	if !os.SameFile(wantInfo, gotInfo) {
		return fmt.Errorf("host %s is not %s", path, want)
	}
	return nil
}
