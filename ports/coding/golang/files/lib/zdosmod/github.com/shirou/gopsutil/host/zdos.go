// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

//go:build zdos

package host

import (
	"fmt"
	"runtime"
	"syscall"
	"time"
)

func zdosUptime() uint64 {
	var i syscall.Sysinfo_t
	syscall.Sysinfo(&i)
	return uint64(i.Uptime)
}

func zdosBoot() uint64 { return uint64(time.Now().Unix()) - zdosUptime() }

func zdosVersion() string {
	v := syscall.OSVersion()
	return fmt.Sprintf("%d.%d.%d", v[0], v[1], v[2])
}

const zdosArch = runtime.GOARCH
