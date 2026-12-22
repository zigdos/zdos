// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

//go:build zdos

package net

import (
	"fmt"
	"syscall"
)

// ZDOS counts frames, not bytes.
func zdosCounters(perNIC bool) ([]IOCountersStat, error) {
	var list []IOCountersStat
	all := IOCountersStat{Name: "all"}
	for i := 0; ; i++ {
		n, ok := syscall.GetNetInterface(i)
		if !ok {
			break
		}
		r, s := n.Traffic()
		list = append(list, IOCountersStat{Name: fmt.Sprintf("NET%d", n.Number), PacketsRecv: r, PacketsSent: s})
		all.PacketsRecv += r
		all.PacketsSent += s
	}
	if !perNIC {
		list = []IOCountersStat{all}
	}
	return list, nil
}
