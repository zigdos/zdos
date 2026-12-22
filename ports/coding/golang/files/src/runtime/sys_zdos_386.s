// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

#include "go_asm.h"
#include "go_tls.h"
#include "textflag.h"

DATA runtime·zdosThreadsName+0(SB)/8, $"threads\x00"
GLOBL runtime·zdosThreadsName(SB), RODATA, $8

// func setldt(slot, base, size uintptr): for rt0_go's m0
TEXT runtime·setldt(SB),NOSPLIT,$4
	MOVL	base+4(FP), AX
	MOVL	AX, 0(SP)
	CALL	runtime·settls(SB)
	RET

// The thread's base for TLS (GS), from the block at base, as on
// Linux: 0(GS) holds the base, -4(GS) g
TEXT runtime·settls(SB),NOSPLIT,$8-4
	MOVL	base+0(FP), CX
	ADDL	$4, CX
	MOVL	CX, 0(CX)
	MOVL	CX, 0(SP)
	MOVL	runtime·zdosThreads(SB), AX
	MOVL	const_zdosThreadsSetTP(AX), AX
	CALL	AX
	RET

// func zdosasm(c *zdosCall): by asmcgocall, on the g0 stack
TEXT runtime·zdosasm(SB),NOSPLIT|NOFRAME,$0
	MOVL	4(SP), CX
	PUSHL	BX
	PUSHL	SI
	PUSHL	DI
	PUSHL	BP
	MOVL	SP, BP
	MOVL	CX, BX
	SUBL	$48, SP
	ANDL	$~15, SP
	LEAL	zdosCall_args(BX), SI
	MOVL	SP, DI
	MOVL	$8, CX
	CLD
	REP; MOVSL
	MOVL	zdosCall_fn(BX), AX
	CALL	AX
	MOVL	AX, zdosCall_r(BX)
	MOVL	DX, zdosCall_rHigh(BX)
	MOVL	zdosCall_errFn(BX), AX
	TESTL	AX, AX
	JZ	done
	CALL	AX
	MOVL	AX, zdosCall_err(BX)
done:
	MOVL	BP, SP
	POPL	BP
	POPL	DI
	POPL	SI
	POPL	BX
	RET

// A new thread's start: the m on the stack
TEXT runtime·tstart_zdos(SB),NOSPLIT|NOFRAME,$0
	MOVL	4(SP), CX
	ANDL	$~15, SP
	SUBL	$16, SP
	MOVL	CX, 8(SP)
	LEAL	m_tls(CX), AX
	MOVL	AX, 0(SP)
	CALL	runtime·settls(SB)
	MOVL	8(SP), CX
	MOVL	m_g0(CX), DX
	MOVL	CX, g_m(DX)
	get_tls(BX)
	MOVL	DX, g(BX)
	CALL	runtime·emptyfunc(SB)
	CALL	runtime·mstart(SB)
	MOVL	$0, 0(SP)
	MOVL	runtime·zdosThreads(SB), AX
	MOVL	const_zdosThreadsExit(AX), AX
	CALL	AX
	INT	$3

// The program's signal handler: the signal on the stack
TEXT runtime·sigtramp_zdos(SB),NOSPLIT|NOFRAME,$0
	MOVL	4(SP), CX
	MOVL	$1, AX
	SHLL	CX, AX
	LOCK
	ORL	AX, runtime·zdosSigs(SB)
	SUBL	$12, SP
	LEAL	runtime·zdosSigs(SB), CX
	MOVL	CX, 0(SP)
	MOVL	$1, 4(SP)
	MOVL	$1, 8(SP)
	MOVL	runtime·zdosThreads(SB), AX
	MOVL	const_zdosThreadsFutexWake(AX), AX
	CALL	AX
	ADDL	$12, SP
	RET
