// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

//go:build zdos

package mem

import "syscall"

func zdosMemory() (*VirtualMemoryStat, error) {
	var i syscall.Sysinfo_t
	if err := syscall.Sysinfo(&i); err != nil {
		return nil, err
	}
	used := i.Totalram - i.Freeram
	return &VirtualMemoryStat{Total: i.Totalram, Available: i.Freeram, Free: i.Freeram, Used: used,
		UsedPercent: float64(used) / float64(max(i.Totalram, 1)) * 100}, nil
}
