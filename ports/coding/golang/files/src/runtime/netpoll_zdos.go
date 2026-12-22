// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package runtime

import (
	"internal/runtime/atomic"
	"internal/runtime/zdos"
	"unsafe"
)

// Polling on a ZDOS event queue (files.queue_events), which is like
// epoll: edge-triggered watches of sockets, pipes and counters.

const (
	zqIn      = 0x001
	zqOut     = 0x004
	zqErr     = 0x008
	zqHup     = 0x010
	zqReadHup = 0x2000
	zqEdge    = 1 << 31

	zqAdd    = 1 // QueueOp
	zqDelete = 3

	zdosNonblocking = 2 // CounterFlags

	zdosFirstFD = 3 // syscall's descriptors are handles + 3
)

type zdosQueueChange struct {
	handle int32
	op     uint32
	events uint32
	_      uint32
	data   uint64
}

type zdosQueueEvent struct {
	events uint32
	_      uint32
	data   uint64
}

var (
	zdosQueue      int32 = -1
	zdosBreak      int32 // the counter netpollBreak adds to
	netpollWakeSig atomic.Uint32
)

func zdosWatch(fd int32, op, events uint32, data uint64) uintptr {
	c := zdosQueueChange{handle: fd, op: op, events: events, data: data}
	var call zdosCall
	call.fn = zdos.FilesApi.QueueEvents
	call.errFn = zdos.ProgramsApi.LastError
	call.args = [8]uintptr{uintptr(zdosQueue), uintptr(unsafe.Pointer(&c)), 1}
	zdoscallg0(&call)
	if int32(call.r) < 0 {
		return uintptr(call.err)
	}
	return 0
}

func netpollinit() {
	zdosQueue = int32(zcall(zdos.FilesApi.QueueCreate, 0, 0, 0, 0, 0, 0))
	zdosBreak = int32(zcall(zdos.ThreadsApi.CounterCreate, 0, zdosNonblocking, 0, 0, 0, 0))
	if zdosQueue < 0 || zdosBreak < 0 {
		throw("runtime: netpollinit failed")
	}
	if zdosWatch(zdosBreak, zqAdd, zqIn, 0) != 0 {
		throw("runtime: netpollinit: no watch of the counter")
	}
}

func netpollIsPollDescriptor(fd uintptr) bool {
	return false // they have no descriptor
}

func netpollopen(fd uintptr, pd *pollDesc) uintptr {
	tp := taggedPointerPack(unsafe.Pointer(pd), pd.fdseq.Load())
	return zdosWatch(int32(fd)-zdosFirstFD, zqAdd, zqIn|zqOut|zqReadHup|zqEdge, uint64(tp))
}

func netpollclose(fd uintptr) uintptr {
	return zdosWatch(int32(fd)-zdosFirstFD, zqDelete, 0, 0)
}

func netpollarm(pd *pollDesc, mode int) {
	throw("runtime: unused")
}

func netpollBreak() {
	if !netpollWakeSig.CompareAndSwap(0, 1) {
		return // one is on its way
	}
	one := uint64(1)
	zcall(zdos.FilesApi.Write, uintptr(zdosBreak), uintptr(unsafe.Pointer(&one)), 8, 0, 0, 0)
}

// netpoll: see netpoll_epoll.go for the delay and the result.
func netpoll(delay int64) (gList, int32) {
	if zdosQueue < 0 {
		return gList{}, 0
	}
	ms := int32(0)
	if delay < 0 {
		ms = -1
	} else if delay > 0 {
		ms = int32(min(max(delay/1e6, 1), 1e9))
	}
	var events [64]zdosQueueEvent
	n := int32(zcall(zdos.FilesApi.QueueEvents, uintptr(zdosQueue), 0, 0, uintptr(unsafe.Pointer(&events)), uintptr(len(events)), uintptr(ms)))
	var toRun gList
	delta := int32(0)
	for i := int32(0); i < n; i++ {
		ev := &events[i]
		if ev.data == 0 {
			if delay != 0 {
				var count uint64
				zcall(zdos.FilesApi.Read, uintptr(zdosBreak), uintptr(unsafe.Pointer(&count)), 8, 0, 0, 0)
				netpollWakeSig.Store(0)
			}
			continue
		}
		mode := int32(0)
		if ev.events&(zqIn|zqReadHup|zqHup|zqErr) != 0 {
			mode += 'r'
		}
		if ev.events&(zqOut|zqHup|zqErr) != 0 {
			mode += 'w'
		}
		tp := taggedPointer(ev.data)
		pd, tag := (*pollDesc)(tp.pointer()), tp.tag()
		if mode != 0 && pd.fdseq.Load() == tag {
			pd.setEventErr(ev.events == zqErr, tag)
			delta += netpollready(&toRun, pd, mode)
		}
	}
	return toRun, delta
}
