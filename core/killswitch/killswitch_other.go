//go:build !windows && !darwin

package killswitch

import "net"

func engage(*net.Interface) error { return nil }

func open() error { return nil }

func release() error { return nil }
