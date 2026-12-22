// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package net

import (
	"syscall"
)

const loopbackIndex = 1

// interfaceTable gives the loopback, then ZDOS's interfaces NET0, NET1 ...
func interfaceTable(ifindex int) ([]Interface, error) {
	var list []Interface
	if ifindex == 0 || ifindex == loopbackIndex {
		list = append(list, Interface{Index: loopbackIndex, MTU: 65535, Name: "lo",
			Flags: FlagUp | FlagRunning | FlagLoopback})
	}
	for i := 0; ; i++ {
		n, ok := syscall.GetNetInterface(i)
		if !ok {
			return list, nil
		}
		index := loopbackIndex + 1 + int(n.Number)
		if ifindex != 0 && ifindex != index {
			continue
		}
		f := Interface{Index: index, MTU: 1500, Name: "NET" + string('0'+rune(n.Number)),
			HardwareAddr: append(HardwareAddr(nil), n.MAC[:]...), Flags: FlagBroadcast}
		if n.Flags&1 != 0 {
			f.Flags |= FlagUp
		}
		if n.Flags&2 != 0 {
			f.Flags |= FlagRunning
		}
		list = append(list, f)
	}
}

func interfaceAddrTable(ifi *Interface) ([]Addr, error) {
	var list []Addr
	if ifi == nil || ifi.Index == loopbackIndex {
		list = append(list, &IPNet{IP: IPv4(127, 0, 0, 1), Mask: CIDRMask(8, 32)})
	}
	for i := 0; ; i++ {
		n, ok := syscall.GetNetInterface(i)
		if !ok {
			return list, nil
		}
		if ifi != nil && ifi.Index != loopbackIndex+1+int(n.Number) || n.Address == [4]byte{} {
			continue
		}
		a, m := n.Address, n.Netmask
		list = append(list, &IPNet{IP: IPv4(a[0], a[1], a[2], a[3]), Mask: IPv4Mask(m[0], m[1], m[2], m[3])})
	}
}

func interfaceMulticastAddrTable(ifi *Interface) ([]Addr, error) {
	return nil, nil
}
