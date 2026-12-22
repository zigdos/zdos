// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

//go:build zdos && 386

package runtime

// BIOS has no paging: a nil pointer reads memory instead of faulting.
// Faults end the program; goroutines stop only at calls.
func zdosFaultEntry() uintptr { return 0 }

const preemptMSupported = false
