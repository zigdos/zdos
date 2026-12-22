// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package runtime

import (
	"internal/abi"
	"internal/goarch"
	"unsafe"
)

// zdosFaultContext is the ZDOS abi.FaultContext on x86_64:
// registers in exception stub order, then the fxsave or xsave area.
type zdosFaultContext struct {
	signal    uint32
	_         uint32
	addr      uint64
	r15       uint64
	r14       uint64
	r13       uint64
	r12       uint64
	r11       uint64
	r10       uint64
	r9        uint64
	r8        uint64
	rbp       uint64
	rdi       uint64
	rsi       uint64
	rdx       uint64
	rcx       uint64
	rbx       uint64
	rax       uint64
	vector    uint64
	errorCode uint64
	rip       uint64
	cs        uint64
	rflags    uint64
	rsp       uint64
	ss        uint64
	fpu       [1024]byte
}

// X15 in the FPU area; fxsave XMM registers start at 160.
const zdosFPUXMM15 = 160 + 15*16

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
	if gp == nil || gp.m == nil {
		return false
	}
	switch c.signal {
	case zdosSIGBUS, zdosSIGFPE, zdosSIGSEGV:
	default:
		return false
	}
	pc := uintptr(c.rip)
	if !findfunc(pc).valid() || !canpanic() {
		return false
	}
	gp.sig = c.signal
	gp.sigcode0 = uintptr(c.vector)
	gp.sigcode1 = uintptr(c.addr)
	gp.sigpc = pc
	sp := uintptr(c.rsp) - goarch.PtrSize
	*(*uintptr)(unsafe.Pointer(sp)) = pc
	c.rsp = uint64(sp)
	c.rip = uint64(abi.FuncPCABIInternal(sigpanic))
	// ABIInternal: g in R14, X15 zero:
	c.r14 = uint64(uintptr(unsafe.Pointer(gp)))
	for i := 0; i < 16; i++ {
		c.fpu[zdosFPUXMM15+i] = 0
	}
	return true
}

// zdosContextSignal handles SIGPROF (a profiling sample) and SIGURG
// (preemptM) as gsignal, from faulttramp_zdos.
// On SIGURG a goroutine at an async safe point resumes in asyncPreempt
// (doSigPreempt on Unix); otherwise the registers stay as they were.
func zdosContextSignal(c *zdosFaultContext, gp *g) bool {
	if gp == nil || gp.m == nil {
		return false
	}
	switch c.signal {
	case zdosSIGPROF:
		sigprof(uintptr(c.rip), uintptr(c.rsp), 0, gp, getg().m)
		return true
	case zdosSIGURG:
	default:
		return false
	}
	if wantAsyncPreempt(gp) {
		if ok, newpc := isAsyncSafePoint(gp, uintptr(c.rip), uintptr(c.rsp), 0); ok {
			sp := uintptr(c.rsp) - goarch.PtrSize
			*(*uintptr)(unsafe.Pointer(sp)) = newpc
			c.rsp = uint64(sp)
			c.rip = uint64(abi.FuncPCABI0(asyncPreempt))
		}
	}
	gp.m.preemptGen.Add(1)
	gp.m.signalPending.Store(0)
	return true
}
