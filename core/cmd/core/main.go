//go:build !android

package main

import (
	"core"
	"core/killswitch"
	"fmt"
	"os"
)

// The Windows uninstaller runs this once the Core is gone, since its filters
// outlive it and would otherwise block the machine until a reboot.
const releaseKillSwitchFlag = "--release-kill-switch"

func main() {
	args := os.Args
	if len(args) <= 1 {
		fmt.Fprintln(os.Stderr, "Arguments error")
		os.Exit(1)
	}
	if args[1] == releaseKillSwitchFlag {
		if err := killswitch.Release(); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		return
	}
	go core.ExitOnTermination()
	core.StartServer(args[1])
}
