// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package runtime

import (
	"internal/runtime/sys"
	"internal/runtime/zdos"
	"unsafe"
)

// ZDOS has no virtual memory: what is reserved is allocated. Chunks of
// its heap are cut here for the runtime; they go back when the program
// ends. Free parts of chunks are kept in a list sorted by address.

const zdosChunk = 1 << 20 // at least

type memRange struct {
	_    sys.NotInHeap
	next *memRange
	size uintptr
}

var zdosMem struct {
	lock mutex
	free *memRange
}

const memRangeUnit = 4096

//go:systemstack
func zdosTake(n, align uintptr) unsafe.Pointer {
	prev := &zdosMem.free
	for r := *prev; r != nil; prev, r = &r.next, r.next {
		at := uintptr(unsafe.Pointer(r))
		p := alignUp(at, align)
		if p+n > at+r.size || p+n < p {
			continue
		}
		// What is left behind it, and before it:
		next := r.next
		if end := p + n; end < at+r.size {
			rest := (*memRange)(unsafe.Pointer(end))
			rest.size = at + r.size - end
			rest.next = next
			next = rest
		}
		if p > at {
			r.size = p - at
			r.next = next
		} else {
			*prev = next
		}
		return unsafe.Pointer(p)
	}
	return nil
}

//go:systemstack
func zdosGive(p, n uintptr) {
	prev := &zdosMem.free
	var before *memRange
	for *prev != nil && uintptr(unsafe.Pointer(*prev)) < p {
		before = *prev
		prev = &before.next
	}
	r := (*memRange)(unsafe.Pointer(p))
	r.size = n
	r.next = *prev
	*prev = r
	if r.next != nil && p+n == uintptr(unsafe.Pointer(r.next)) {
		r.size += r.next.size
		r.next = r.next.next
	}
	if before != nil && uintptr(unsafe.Pointer(before))+before.size == p {
		before.size += r.size
		before.next = r.next
	}
}

func zdosAlloc(n, align uintptr) unsafe.Pointer {
	var at uintptr // no pointer: no write barrier
	systemstack(func() {
		n = alignUp(n, memRangeUnit)
		align = max(align, memRangeUnit)
		lock(&zdosMem.lock)
		p := zdosTake(n, align)
		if p == nil {
			// Room to align in, what is over is used for the rest:
			want := max(n+align, zdosChunk)
			c := zcall(zdos.MemoryApi.Alloc, want, 0, 0, 0, 0, 0)
			if c != 0 && uint64(c)+uint64(want) <= 1<<heapAddrBits {
				at := alignUp(c, memRangeUnit)
				zdosGive(at, alignDown(c+want, memRangeUnit)-at)
				p = zdosTake(n, align)
			}
		}
		unlock(&zdosMem.lock)
		if p != nil {
			memclrNoHeapPointers(p, n)
		}
		at = uintptr(p)
	})
	return unsafe.Pointer(at)
}

//go:nosplit
func sysAllocOS(n uintptr, _ string) unsafe.Pointer {
	return zdosAlloc(n, memRangeUnit)
}

func sysFreeOS(v unsafe.Pointer, n uintptr) {
	systemstack(func() {
		lock(&zdosMem.lock)
		zdosGive(uintptr(v), alignUp(n, memRangeUnit))
		unlock(&zdosMem.lock)
	})
}

func sysUnusedOS(v unsafe.Pointer, n uintptr)           {}
func sysUsedOS(v unsafe.Pointer, n uintptr)             {}
func sysHugePageOS(v unsafe.Pointer, n uintptr)         {}
func sysNoHugePageOS(v unsafe.Pointer, n uintptr)       {}
func sysHugePageCollapseOS(v unsafe.Pointer, n uintptr) {}
func sysMapOS(v unsafe.Pointer, n uintptr, _ string)    {}
func sysFaultOS(v unsafe.Pointer, n uintptr)            {}
func sysReserveOS(v unsafe.Pointer, n uintptr, _ string) unsafe.Pointer {
	if v != nil {
		return nil // nothing can be had at a place of one's choice
	}
	return zdosAlloc(n, memRangeUnit)
}

func needZeroAfterSysUnusedOS() bool { return true }
