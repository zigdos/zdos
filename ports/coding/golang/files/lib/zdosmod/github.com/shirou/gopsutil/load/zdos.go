// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

//go:build zdos

package load

import "syscall"

// Only what runs now is known: one load for all three times.
func zdosLoad() (*AvgStat, error) {
	n := 0.0
	for _, t := range syscall.Tasks() {
		if t.State == 1 || t.State == 2 {
			n++
		}
	}
	return &AvgStat{Load1: n, Load5: n, Load15: n}, nil
}
