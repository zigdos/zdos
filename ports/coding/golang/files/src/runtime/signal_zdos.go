// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package runtime

import "internal/runtime/zdos"

// sigpanic turns a fault into a panic: zdosFault makes the faulting
// instruction call it where ZDOS resumes faults (metal editions);
// elsewhere ZDOS ends the program.
// gp.sigcode0 is the CPU exception, gp.sigcode1 the address.
func sigpanic() {
	gp := getg()
	if !canpanic() {
		throw("unexpected signal during runtime execution")
	}
	switch gp.sig {
	case zdosSIGBUS, zdosSIGSEGV:
		if gp.sigcode1 < 0x1000 {
			panicmem()
		}
		// Support runtime/debug.SetPanicOnFault.
		if gp.paniconfault {
			panicmemAddr(gp.sigcode1)
		}
		print("unexpected fault address ", hex(gp.sigcode1), "\n")
		throw("fault")
	case zdosSIGFPE:
		if gp.sigcode0 == 0 { // divide error
			panicdivide()
		}
		panicfloat()
	}
	if gp.sig == 0 {
		panicmem() // no fault: a call the compiler made
	}
	throw("unexpected signal")
}

// ZDOS signal numbers
const (
	zdosSIGBUS  = 7
	zdosSIGFPE  = 8
	zdosSIGSEGV = 11
	zdosSIGURG  = 23 // async preemption (preemptM)
	zdosSIGPROF = 27 // CPU profiling (setThreadCPUProfiler)

	zdosTimerCPU = 0x100 // set_timer: thread CPU time
)

func initsig(preinit bool)           {}
func sigsave(p *sigset)              {}
func msigrestore(sigmask sigset)     {}
func clearSignalHandlers()           {}
func sigblock(exiting bool)          {}
func setProcessCPUProfiler(hz int32) {}

// setThreadCPUProfiler sends SIGPROF per 1/hz second of CPU time;
// zdosContextSignal calls sigprof.
func setThreadCPUProfiler(hz int32) {
	getg().m.profilehz = hz
	if !zdosFaults {
		return
	}
	var period uintptr
	if hz > 0 {
		period = uintptr(1e9 / hz)
	}
	zcall(zdos.SignalsApi.SetTimer, zdosSIGPROF|zdosTimerCPU, period, period, 0, 0, 0)
}

func signame(sig uint32) string { return "" }

type gsignalStack struct{}
