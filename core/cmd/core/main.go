//go:build !android

package main

import (
	"core"
	"core/killswitch"
	"fmt"
	"os"
	"runtime"
)

// The Windows uninstaller runs this once the Core is gone, since its filters
// outlive it and would otherwise block the machine until a reboot.
const releaseKillSwitchFlag = "--release-kill-switch"

const removeWSLGuardFlag = "--remove-wsl-guard"

func main() {
	args := os.Args
	if len(args) <= 1 {
		fmt.Fprintln(os.Stderr, "Arguments error")
		os.Exit(1)
	}
	if args[1] == releaseKillSwitchFlag {
		if runtime.GOOS == "darwin" && os.Getuid() != 0 {
			fmt.Fprintln(os.Stderr, "releasing the kill switch needs an administrator")
			os.Exit(1)
		}
		if err := killswitch.Release(); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		return
	}
	if args[1] == removeWSLGuardFlag {
		if err := killswitch.RemoveWSLGuard(); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		return
	}
	go core.ExitOnTermination()
	core.StartServer(args[1])
}
