// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package runtime

import "unsafe"

// syscall_zdosccall calls fn, a C function of a library (.ZDL), for
// syscall.SyscallN. Libraries use C's calling convention: on amd64 that is
// System V, not the Windows x64 convention of ZDOS's own functions.
//
//go:linkname syscall_zdosccall syscall.zdosccall
//go:nosplit
func syscall_zdosccall(fn uintptr, args *[8]uintptr) (r, rHigh uintptr) {
	c := zdosCall{fn: fn, args: *args}
	cgocall(unsafe.Pointer(zdosCFunc()), noescape(unsafe.Pointer(&c)))
	return c.r, c.rHigh
}
