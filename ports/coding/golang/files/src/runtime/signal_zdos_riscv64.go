// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package runtime

import (
	"internal/abi"
	"unsafe"
)

// zdosFaultContext is the ZDOS abi.FaultContext on riscv64.
type zdosFaultContext struct {
	signal uint32
	kind   uint32 // 1: a context signal (SIGURG)
	addr   uint64
	pc     uint64
	x      [31]uint64 // x[0]: x1 (ra), x[1]: x2 (sp), x[26]: x27 (g)
	status uint64
	fcsr   uint64
	f      [32]uint64
}

// SIGURG brings the preempted registers when zdosFaults is set.
const preemptMSupported = true

func faulttramp_zdos()

func zdosFaultEntry() uintptr { return abi.FuncPCABI0(faulttramp_zdos) }

// zdosFault, called by faulttramp_zdos on the gsignal stack, resumes
// a fault in Go code in sigpanic as if the faulting instruction had
// called it (preparePanic on Unix).
// It returns false to let ZDOS end the program.
//
//go:nosplit
//go:nowritebarrierrec
func zdosFault(c *zdosFaultContext, gp *g) bool {
	switch c.signal {
	case zdosSIGBUS, zdosSIGFPE, zdosSIGSEGV:
	default:
		return false
	}
	pc := uintptr(c.pc)
	if !findfunc(pc).valid() || gp == nil || gp.m == nil || !canpanic() {
		return false
	}
	gp.sig = c.signal
	gp.sigcode0 = 0
	gp.sigcode1 = uintptr(c.addr)
	gp.sigpc = pc
	// Push RA so a leaf frame shows; the faulting pc calls sigpanic:
	sp := uintptr(c.x[1]) - 8
	*(*uint64)(unsafe.Pointer(sp)) = c.x[0]
	c.x[1] = uint64(sp)
	c.x[0] = uint64(pc)
	c.x[26] = uint64(uintptr(unsafe.Pointer(gp)))
	c.pc = uint64(abi.FuncPCABIInternal(sigpanic))
	return true
}

// zdosContextSignal handles SIGPROF (a profiling sample) and SIGURG
// (preemptM) as gsignal, from faulttramp_zdos. On SIGURG a goroutine
// at an async safe point resumes in asyncPreempt (doSigPreempt and
// pushCall on Unix); otherwise the registers stay as they were.
func zdosContextSignal(c *zdosFaultContext, gp *g) bool {
	if gp == nil || gp.m == nil {
		return false
	}
	switch c.signal {
	case zdosSIGPROF:
		sigprof(uintptr(c.pc), uintptr(c.x[1]), uintptr(c.x[0]), gp, getg().m)
		return true
	case zdosSIGURG:
	default:
		return false
	}
	if wantAsyncPreempt(gp) {
		if ok, newpc := isAsyncSafePoint(gp, uintptr(c.pc), uintptr(c.x[1]), uintptr(c.x[0])); ok {
			sp := uintptr(c.x[1]) - 8
			*(*uint64)(unsafe.Pointer(sp)) = c.x[0]
			c.x[1] = uint64(sp)
			c.x[0] = uint64(newpc)
			c.pc = uint64(abi.FuncPCABI0(asyncPreempt))
		}
	}
	gp.m.preemptGen.Add(1)
	gp.m.signalPending.Store(0)
	return true
}
