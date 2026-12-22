// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

//go:build zdos && !amd64

package runtime

import "internal/abi"

// C's calling convention is ZDOS's here: zdosasm calls both.
func zdosCFunc() uintptr { return abi.FuncPCABI0(zdosasm) }
