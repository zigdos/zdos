// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

#include "textflag.h"

// ZDOS enters with its Start record in R0.
TEXT _rt0_arm64_zdos(SB),NOSPLIT|NOFRAME,$0
	MOVD	R0, R19
	// The relocation table, done with, is where the bss starts:
	MOVD	$runtime·text(SB), R1
	SUB	$4096, R1	// the header
	LDP	32(R1), (R2, R3)
	ADD	R1, R2
	ADD	R1, R3
zero:
	CMP	R3, R2
	BHS	zeroed
	MOVD.P	ZR, 8(R2)
	B	zero
zeroed:
	MOVD	$runtime·zdosStart(SB), R1
	MOVD	R0, (R1)
	MOVD	32(R19), R9	// Start.group
	MOVD	$runtime·zdosThreadsName(SB), R0
	MOVD	$7, R1
	BL	(R9)
	MOVD	$runtime·zdosThreads(SB), R1
	MOVD	R0, (R1)
	MOVD	$0, R0	// argc, argv: read from Start
	MOVD	$0, R1
	B	runtime·rt0_go(SB)

TEXT _rt0_arm64_zdos_lib(SB),NOSPLIT,$0
	BRK
