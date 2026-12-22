// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

#include "textflag.h"

// ZDOS enters with its Start record in CX (the Microsoft calling
// convention) on a stack of 1 MB; Go never returns, it calls exit.
TEXT _rt0_amd64_zdos(SB),NOSPLIT|NOFRAME,$0
	CLD
	// The relocation table, done with, is where the bss starts:
	MOVQ	CX, R8
	LEAQ	runtime·text(SB), AX
	SUBQ	$4096, AX	// the header
	MOVQ	32(AX), DI
	MOVQ	40(AX), CX
	SUBQ	DI, CX
	ADDQ	AX, DI
	XORL	AX, AX
	REP; STOSB
	MOVQ	R8, CX
	MOVQ	CX, runtime·zdosStart(SB)
	ANDQ	$~15, SP
	SUBQ	$48, SP
	// The table of group "threads", for the thread pointer:
	MOVQ	32(CX), AX	// Start.group
	LEAQ	runtime·zdosThreadsName(SB), CX
	MOVQ	$7, DX
	CALL	AX
	MOVQ	AX, runtime·zdosThreads(SB)
	MOVQ	$0, DI	// argc, argv: read from Start
	MOVQ	$0, SI
	JMP	runtime·rt0_go(SB)

TEXT _rt0_amd64_zdos_lib(SB),NOSPLIT,$0
	INT	$3
