// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package runtime

import (
	"internal/runtime/atomic"
	"internal/runtime/zdos"
	_ "unsafe"
)

// Signals: ZDOS calls the handler (sigtramp_zdos) on the stack of
// whatever runs, so it only notes the signal in zdosSigs and wakes
// signal_recv's futex. A signal nobody asked for does what ZDOS does.

const _NSIG = 32

var (
	zdosSigs       uint32 // noted, not yet received (a futex)
	zdosSigWanted  atomic.Uint32
	zdosSigIgnored atomic.Uint32
)

func zdosSetHandler() {
	entry := uintptr(0)
	caught, ignored := zdosSigWanted.Load(), zdosSigIgnored.Load()
	if caught != 0 {
		entry = zdosSigEntry()
	}
	systemstack(func() { zdosHandlerCall(entry, caught, ignored) })
}

//go:linkname signal_recv os/signal.signal_recv
func signal_recv() uint32 {
	for {
		all := atomic.Load(&zdosSigs)
		if all == 0 {
			entersyscallblock()
			futexsleep(&zdosSigs, 0, -1)
			exitsyscall()
			continue
		}
		for s := uint32(0); s < _NSIG; s++ {
			if all&(1<<s) != 0 {
				atomic.And32(&zdosSigs, ^uint32(1<<s))
				return s
			}
		}
	}
}

//go:linkname signalWaitUntilIdle os/signal.signalWaitUntilIdle
func signalWaitUntilIdle() {
	for atomic.Load(&zdosSigs) != 0 {
		Gosched()
	}
}

//go:linkname signal_enable os/signal.signal_enable
func signal_enable(s uint32) {
	if s < _NSIG {
		zdosSigWanted.Or(1 << s)
		zdosSigIgnored.And(^uint32(1 << s))
		zdosSetHandler()
	}
}

//go:linkname signal_disable os/signal.signal_disable
func signal_disable(s uint32) {
	if s < _NSIG {
		zdosSigWanted.And(^uint32(1 << s))
		zdosSigIgnored.And(^uint32(1 << s))
		zdosSetHandler()
	}
}

//go:linkname signal_ignore os/signal.signal_ignore
func signal_ignore(s uint32) {
	if s < _NSIG {
		zdosSigWanted.And(^uint32(1 << s))
		zdosSigIgnored.Or(1 << s)
		zdosSetHandler()
	}
}

//go:linkname signal_ignored os/signal.signal_ignored
func signal_ignored(s uint32) bool {
	return s < _NSIG && zdosSigIgnored.Load()&(1<<s) != 0
}

var _ = zdos.ENone
