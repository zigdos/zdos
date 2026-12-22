// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

#include "textflag.h"

// ZDOS enters with its Start record in A0.
TEXT _rt0_riscv64_zdos(SB),NOSPLIT|NOFRAME,$0
	MOV	A0, S1
	// The relocation table, done with, is where the bss starts:
	MOV	$runtime·text(SB), T0
	MOV	$4096, T1
	SUB	T1, T0	// the header
	MOV	32(T0), T1
	MOV	40(T0), T2
	ADD	T0, T1
	ADD	T0, T2
zero:
	BGEU	T1, T2, zeroed
	MOV	ZERO, (T1)
	ADD	$8, T1
	JMP	zero
zeroed:
	MOV	$runtime·zdosStart(SB), T0
	MOV	A0, (T0)
	MOV	32(S1), T1	// Start.group
	MOV	$runtime·zdosThreadsName(SB), A0
	MOV	$7, A1
	JALR	RA, T1
	MOV	$runtime·zdosThreads(SB), T0
	MOV	A0, (T0)
	MOV	$0, A0	// argc, argv: read from Start
	MOV	$0, A1
	JMP	runtime·rt0_go(SB)

TEXT _rt0_riscv64_zdos_lib(SB),NOSPLIT,$0
	EBREAK
