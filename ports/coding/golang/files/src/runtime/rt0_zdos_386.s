// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

#include "textflag.h"

// ZDOS enters with its Start record on the stack (cdecl).
TEXT _rt0_386_zdos(SB),NOSPLIT|NOFRAME,$0
	CLD
	// The relocation table, done with, is where the bss starts:
	LEAL	runtime·text(SB), AX
	SUBL	$4096, AX	// the header
	MOVL	32(AX), DI
	MOVL	40(AX), CX
	SUBL	DI, CX
	ADDL	AX, DI
	XORL	AX, AX
	REP; STOSB
	MOVL	4(SP), CX
	MOVL	CX, runtime·zdosStart(SB)
	ANDL	$~15, SP
	SUBL	$16, SP
	MOVL	16(CX), AX	// Start.group
	LEAL	runtime·zdosThreadsName(SB), CX
	MOVL	CX, 0(SP)
	MOVL	$7, 4(SP)
	CALL	AX
	MOVL	AX, runtime·zdosThreads(SB)
	SUBL	$8, SP
	MOVL	$0, 0(SP)	// argc, argv: read from Start
	MOVL	$0, 4(SP)
	JMP	runtime·rt0_go(SB)

TEXT _rt0_386_zdos_lib(SB),NOSPLIT,$0
	INT	$3
