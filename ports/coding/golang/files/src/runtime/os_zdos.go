// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package runtime

import (
	"internal/abi"
	"internal/goarch"
	"internal/runtime/atomic"
	"internal/runtime/sys"
	"internal/runtime/zdos"
	"unsafe"
)

// ZDOS's program interface is groups of function tables
// (internal/runtime/zdos). A call runs on the g0 stack (asmcgocall):
// ZDOS's code uses the stack of its caller.

// zdosCall is one call: fn(args...), then errFn() for the thread's error.
type zdosCall struct {
	fn    uintptr
	args  [8]uintptr
	r     uintptr
	rHigh uintptr // 386: the upper half of a 64-bit result
	errFn uintptr // 0: the error isn't asked for
	err   uint32
}

const (
	zdosThreadsSetTP = unsafe.Offsetof(zdos.Threads{}.SetThreadPointer)
	zdosThreadsExit  = unsafe.Offsetof(zdos.Threads{}.Exit)

	zdosThreadsFutexWake = unsafe.Offsetof(zdos.Threads{}.FutexWake)
	zdosThreadsLocal     = unsafe.Offsetof(zdos.Threads{}.Local)
)

// The Start record and the table of group "threads", from rt0.
var (
	zdosStart   *zdosStartRecord
	zdosThreads uintptr
)

type zdosStartRecord struct {
	version      uint32
	args         *byte
	argsLen      uintptr
	notSupported uintptr
	group        uintptr
}

func zdosasm(c *zdosCall)
func tstart_zdos()
func sigtramp_zdos()

//go:nosplit
//go:cgo_unsafe_args
func zcall(fn uintptr, a0, a1, a2, a3, a4, a5 uintptr) uintptr {
	c := zdosCall{fn: fn}
	c.args = [8]uintptr{a0, a1, a2, a3, a4, a5}
	asmcgocall(unsafe.Pointer(abi.FuncPCABI0(zdosasm)), noescape(unsafe.Pointer(&c)))
	return c.r
}

// zcall64 is for calls whose result has 64 bits.
//
//go:nosplit
func zcall64(fn uintptr) uint64 {
	c := zdosCall{fn: fn}
	asmcgocall(unsafe.Pointer(abi.FuncPCABI0(zdosasm)), noescape(unsafe.Pointer(&c)))
	if goarch.PtrSize == 4 {
		return uint64(c.r) | uint64(c.rHigh)<<32
	}
	return uint64(c.r)
}

// The result of a call that returns a bool: only its low byte is set.
//
//go:nosplit
func zbool(r uintptr) bool { return uint8(r) != 0 }

// syscall_zdoscall is syscall's (and net's, os's) way to call ZDOS.
//
//go:linkname syscall_zdoscall syscall.zdoscall
//go:nosplit
func syscall_zdoscall(fn uintptr, args *[8]uintptr) (r uintptr, rHigh uintptr, err uint32) {
	c := zdosCall{fn: fn, args: *args, errFn: zdos.ProgramsApi.LastError}
	cgocall(unsafe.Pointer(abi.FuncPCABI0(zdosasm)), noescape(unsafe.Pointer(&c)))
	return c.r, c.rHigh, c.err
}

func zdosGroup(name string) unsafe.Pointer {
	p := zcall(zdosStart.group, uintptr(unsafe.Pointer(unsafe.StringData(name))), uintptr(len(name)), 0, 0, 0, 0)
	if p == 0 {
		throw("ZDOS lacks a group of functions: a newer ZDOS is needed")
	}
	return unsafe.Pointer(p)
}

type mOS struct {
	waitsema uint32 // for lock_futex.go
	thread   uint32 // its task id
}

type sigset uint64

const (
	_SIG_SETMASK = 2
	zdosStack    = 256 * 1024 // a thread's
)

var getCPUCountOnce int32

func getCPUCount() int32 {
	n := int32(zcall(zdos.CoresApi.Count, 0, 0, 0, 0, 0, 0))
	if n < 1 {
		n = 1
	}
	return n
}

func osinit() {
	zdos.ThreadsApi = (*zdos.Threads)(unsafe.Pointer(zdosThreads))
	zdos.ConsoleApi = (*zdos.Console)(zdosGroup("console"))
	zdos.MemoryApi = (*zdos.Memory)(zdosGroup("memory"))
	zdos.FilesApi = (*zdos.Files)(zdosGroup("files"))
	zdos.TimeApi = (*zdos.Time)(zdosGroup("time"))
	zdos.ProgramsApi = (*zdos.Programs)(zdosGroup("programs"))
	zdos.SystemApi = (*zdos.System)(zdosGroup("system"))
	zdos.TasksApi = (*zdos.Tasks)(zdosGroup("tasks"))
	zdos.SignalsApi = (*zdos.Signals)(zdosGroup("signals"))
	zdos.CoresApi = (*zdos.Cores)(zdosGroup("cores"))
	zdos.NetApi = (*zdos.Net)(zdosGroup("net"))
	zdos.DrivesApi = (*zdos.Drives)(zdosGroup("drives"))
	// Faults in Go code as panics, where ZDOS resumes faults (zdosFault):
	if e := zdosFaultEntry(); e != 0 {
		zdosFaults = zbool(zcall(zdos.SignalsApi.SetFaultHandler, e, 0, 0, 0, 0, 0))
		// SIGURG and SIGPROF with the registers, for preemptM and sigprof:
		if zdosFaults && !zbool(zcall(zdos.SignalsApi.SetContextSignals, 1<<zdosSIGURG|1<<zdosSIGPROF, 0, 0, 0, 0, 0)) {
			zdosFaults = false
		}
	}
	zdosYield.fn = zdos.TasksApi.Yield
	argc = 0 // zdosArgs; arm64 passed it below the stack pointer
	physPageSize = 4096
	numCPUStartup = getCPUCount()
}

// goargs found none (rt0 gives argc 0): the command line is in the Start record,
// split as the C library does: blanks apart, "..." together, \" a quote.
func zdosArgs() {
	line := unsafe.Slice(zdosStart.args, zdosStart.argsLen)
	var path [1024]byte
	n := zcall(zdos.ProgramsApi.ProgramPath, uintptr(unsafe.Pointer(&path)), uintptr(len(path)), 0, 0, 0, 0)
	argslice = append(argslice, string(path[:min(n, uintptr(len(path)))]))
	for i := 0; ; {
		for i < len(line) && (line[i] == ' ' || line[i] == '\t') {
			i++
		}
		if i >= len(line) {
			break
		}
		var arg []byte
		quoted := false
		for ; i < len(line); i++ {
			c := line[i]
			if c == '\\' {
				// Backslashes before a quote: each two are one
				j := i
				for j < len(line) && line[j] == '\\' {
					j++
				}
				if j < len(line) && line[j] == '"' {
					for k := 0; k < (j-i)/2; k++ {
						arg = append(arg, '\\')
					}
					if (j-i)%2 == 1 {
						arg = append(arg, '"')
						i = j
					} else {
						i = j - 1
					}
					continue
				}
				arg = append(arg, line[i:j]...)
				i = j - 1
				continue
			}
			if c == '"' {
				quoted = !quoted
				continue
			}
			if !quoted && (c == ' ' || c == '\t') {
				break
			}
			arg = append(arg, c)
		}
		argslice = append(argslice, string(arg))
	}
}

func goenvs() {
	zdosArgs()
	buf := make([]byte, 4096)
	for i := uintptr(0); ; i++ {
		n := int(int32(zcall(zdos.ProgramsApi.VarAt, i, uintptr(unsafe.Pointer(&buf[0])), uintptr(len(buf)), 0, 0, 0)))
		if n < 0 {
			break
		}
		if n > len(buf) {
			buf = make([]byte, n)
			zcall(zdos.ProgramsApi.VarAt, i, uintptr(unsafe.Pointer(&buf[0])), uintptr(len(buf)), 0, 0, 0)
		}
		envs = append(envs, string(buf[:n]))
	}
}

//go:nosplit
func exit(code int32) {
	zcall(zdos.ProgramsApi.Exit, uintptr(uint8(code)), 0, 0, 0, 0, 0)
}

//go:nosplit
func exitThread(wait *atomic.Uint32) {
	// Threads end by mstart's return (mStackIsSystemAllocated).
	throw("exitThread")
}

//go:nosplit
func crash() {
	exit(2)
}

// One for all threads: there are no arguments, and the result isn't
// looked at. Little stack is left where the runtime yields.
var zdosYield zdosCall

//go:nosplit
func osyield() {
	asmcgocall(unsafe.Pointer(abi.FuncPCABI0(zdosasm)), unsafe.Pointer(&zdosYield))
}

//go:nosplit
func osyield_no_g() { osyield() }

//go:nosplit
func usleep(usec uint32) {
	systemstack(func() { usleepNanos(int64(usec) * 1000) })
}

//go:nosplit
func usleepNanos(ns int64) {
	until := uint64(nanotime1() + ns)
	if goarch.PtrSize == 4 {
		zcall(zdos.TimeApi.NapUntil, uintptr(uint32(until)), uintptr(until>>32), 0, 0, 0, 0)
	} else {
		zcall(zdos.TimeApi.NapUntil, uintptr(until), 0, 0, 0, 0, 0)
	}
}

//go:nosplit
func usleep_no_g(usec uint32) { usleep(usec) }

//go:nosplit
func nanotime1() int64 {
	return int64(zcall64(zdos.TimeApi.Nanos))
}

// The clock has whole seconds: counted on from its last change.
var zdosClock struct {
	lock mutex
	sec  int64 // the date, seconds since 1970, when mono was
	mono int64
	read int64 // when the clock was read last
}

type zdosTime struct {
	year                                  uint16
	month, day, hour, minute, second, pad uint8
}

func walltime() (sec int64, nsec int32) {
	c := &zdosClock
	lock(&c.lock)
	now := nanotime1()
	if c.read == 0 || now-c.read > 1e9 {
		c.read = now
		var t zdosTime
		zcall(zdos.TimeApi.Get, uintptr(unsafe.Pointer(&t)), 0, 0, 0, 0, 0)
		s := zdosSeconds(&t)
		// Off by more than its step: it was set (or first read)
		at := c.sec + (now-c.mono)/1e9
		if s-at > 1 || at-s > 1 {
			c.sec, c.mono = s, now
		}
	}
	d := now - c.mono
	sec, nsec = c.sec+d/1e9, int32(d%1e9)
	unlock(&c.lock)
	return
}

func zdosSeconds(t *zdosTime) int64 {
	if t.year == 0 {
		return 0
	}
	y, m := int64(t.year), int64(t.month)
	if m <= 2 {
		y--
		m += 12
	}
	days := 365*y + y/4 - y/100 + y/400 + (153*(m-3)+2)/5 + int64(t.day) - 1 - 719468
	return days*86400 + int64(t.hour)*3600 + int64(t.minute)*60 + int64(t.second)
}

// FUTEXES (lock_futex.go)

//go:nosplit
func futexsleep(addr *uint32, val uint32, ns int64) {
	systemstack(func() {
		ms := int32(-1)
		if ns >= 0 {
			ms = int32(min((ns+999999)/1000000, 1<<31-1))
		}
		zcall(zdos.ThreadsApi.FutexWait, uintptr(unsafe.Pointer(addr)), uintptr(val), uintptr(ms), 1, 0, 0)
	})
}

//go:nosplit
func futexwakeup(addr *uint32, cnt uint32) {
	systemstack(func() {
		zcall(zdos.ThreadsApi.FutexWake, uintptr(unsafe.Pointer(addr)), uintptr(cnt), 1, 0, 0, 0)
	})
}

// THREADS

//go:nowritebarrier
func newosproc(mp *m) {
	mp.g0.stack.hi = zdosStack - 8192 // the size, for mstart
	id := int32(zcall(zdos.ThreadsApi.Create, abi.FuncPCABI0(tstart_zdos), uintptr(unsafe.Pointer(mp)), zdosStack, ^uintptr(0), 0, 0))
	if id < 0 {
		print("runtime: failed to create a thread (", mcount(), " now)\n")
		throw("newosproc")
	}
	zcall(zdos.ThreadsApi.Detach, uintptr(id), 0, 0, 0, 0, 0)
}

func mpreinit(mp *m) {
	mp.gsignal = malg(32 * 1024)
	mp.gsignal.m = mp
}

func minit() {
	mp := getg().m
	mp.thread = uint32(zcall(zdos.TasksApi.Id, 0, 0, 0, 0, 0, 0))
	mp.procid = uint64(mp.thread)
	// For the signal handler, which starts without g:
	zcall(zdos.ThreadsApi.SetLocal, uintptr(unsafe.Pointer(mp)), 0, 0, 0, 0, 0)
	// The fault handler runs on the gsignal stack:
	if zdosFaults {
		zcall(zdos.SignalsApi.SetFaultStack, mp.gsignal.stack.hi, 0, 0, 0, 0, 0)
	}
}

// zdosFaults reports whether ZDOS took the fault handler (osinit).
var zdosFaults bool

//go:nosplit
func unminit() {}

func mdestroy(mp *m) {}

func libpreinit() {}

func newosproc0(stacksize uintptr, fn unsafe.Pointer) { throw("newosproc0") }

// preemptM asks ZDOS for mp's registers where its thread is next
// preempted (zdosContextSignal); without zdosFaults goroutines stop
// at their calls only.
func preemptM(mp *m) {
	if !zdosFaults {
		return
	}
	if mp.signalPending.CompareAndSwap(0, 1) {
		zcall(zdos.SignalsApi.Send, uintptr(mp.thread), zdosSIGURG, 0, 0, 0, 0)
	}
}

func readRandom(r []byte) int {
	if len(r) == 0 || !zbool(zcall(zdos.SystemApi.Random, uintptr(unsafe.Pointer(&r[0])), uintptr(len(r)), 0, 0, 0, 0)) {
		return 0
	}
	return len(r)
}

// write1 is the runtime's own output (panics, print): to the error
// stream, or (fd 1) the output.
//
//go:nosplit
func write1(fd uintptr, buf unsafe.Pointer, n int32) int32 {
	fn := zdos.ConsoleApi.PrintError
	if fd == 1 {
		fn = zdos.ConsoleApi.Print
	}
	zcall(fn, uintptr(buf), uintptr(n), 0, 0, 0, 0)
	return n
}

//go:linkname os_sigpipe os.sigpipe
func os_sigpipe() { exit(2) }

var _ = sys.GetCallerPC

//go:nosplit
func zdoscallg0(c *zdosCall) {
	asmcgocall(unsafe.Pointer(abi.FuncPCABI0(zdosasm)), noescape(unsafe.Pointer(c)))
}

func zdosSigEntry() uintptr { return abi.FuncPCABI0(sigtramp_zdos) }

// The masks are 64-bit arguments: two words each on 386.
func zdosHandlerCall(entry uintptr, caught, ignored uint32) {
	if goarch.PtrSize == 4 {
		zcall(zdos.SignalsApi.SetHandler, entry, uintptr(caught), 0, uintptr(ignored), 0, 0)
	} else {
		zcall(zdos.SignalsApi.SetHandler, entry, uintptr(caught), uintptr(ignored), 0, 0, 0)
	}
}
