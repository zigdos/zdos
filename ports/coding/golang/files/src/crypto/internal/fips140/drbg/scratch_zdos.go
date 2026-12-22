// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

package drbg

import (
	entropy "crypto/internal/entropy/v1.0.0"
	"sync"
)

// scratch is as in scratch_bss.go, but allocated at first use: on ZDOS
// all of .bss is memory in use.
var scratch = sync.OnceValue(func() *entropy.ScratchBuffer { return new(entropy.ScratchBuffer) })
