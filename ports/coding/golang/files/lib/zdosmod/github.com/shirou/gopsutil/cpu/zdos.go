// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

//go:build zdos

package cpu

import (
	"runtime"
	"syscall"
)

func zdosTimes() ([]TimesStat, error) {
	total, idle := syscall.CPUTimes()
	return []TimesStat{{CPU: "cpu-total", User: float64(total-idle) / 1000, Idle: float64(idle) / 1000}}, nil
}

func zdosInfo() ([]InfoStat, error) {
	i := syscall.GetCPUInfo()
	return []InfoStat{{ModelName: i.Name, Mhz: float64(i.MHz), Cores: int32(runtime.NumCPU())}}, nil
}
