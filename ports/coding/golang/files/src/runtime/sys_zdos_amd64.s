// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

#include "go_asm.h"
#include "go_tls.h"
#include "textflag.h"

DATA runtime·zdosThreadsName+0(SB)/8, $"threads\x00"
GLOBL runtime·zdosThreadsName(SB), RODATA, $8

// The thread's base for TLS (FS): DI, such that -8(FS) is 0(DI)
TEXT runtime·settls(SB),NOSPLIT,$40
	ADDQ	$8, DI
	MOVQ	DI, CX
	MOVQ	runtime·zdosThreads(SB), AX
	MOVQ	const_zdosThreadsSetTP(AX), AX
	CALL	AX
	RET

// func zdosasm(c *zdosCall): by asmcgocall, c in DI, on the g0 stack
TEXT runtime·zdosasm(SB),NOSPLIT|NOFRAME,$0
	SUBQ	$88, SP
	MOVQ	DI, 80(SP)
	MOVQ	DI, R11
	MOVQ	(zdosCall_args+32)(R11), AX
	MOVQ	AX, 32(SP)
	MOVQ	(zdosCall_args+40)(R11), AX
	MOVQ	AX, 40(SP)
	MOVQ	(zdosCall_args+48)(R11), AX
	MOVQ	AX, 48(SP)
	MOVQ	(zdosCall_args+56)(R11), AX
	MOVQ	AX, 56(SP)
	MOVQ	zdosCall_fn(R11), AX
	MOVQ	(zdosCall_args+0)(R11), CX
	MOVQ	(zdosCall_args+8)(R11), DX
	MOVQ	(zdosCall_args+16)(R11), R8
	MOVQ	(zdosCall_args+24)(R11), R9
	CALL	AX
	MOVQ	80(SP), R11
	MOVQ	AX, zdosCall_r(R11)
	// The thread's error of this call, on the same thread:
	MOVQ	zdosCall_errFn(R11), AX
	TESTQ	AX, AX
	JZ	done
	CALL	AX
	MOVQ	80(SP), R11
	MOVL	AX, zdosCall_err(R11)
done:
	ADDQ	$88, SP
	RET

// func zdosasmc(c *zdosCall): zdosasm for a C function (System V), by
// asmcgocall, c in DI, on the g0 stack; arguments 7 and 8 on the stack
TEXT runtime·zdosasmc(SB),NOSPLIT|NOFRAME,$0
	SUBQ	$24, SP
	MOVQ	DI, 16(SP)
	MOVQ	DI, R11
	MOVQ	(zdosCall_args+48)(R11), AX
	MOVQ	AX, 0(SP)
	MOVQ	(zdosCall_args+56)(R11), AX
	MOVQ	AX, 8(SP)
	MOVQ	(zdosCall_args+0)(R11), DI
	MOVQ	(zdosCall_args+8)(R11), SI
	MOVQ	(zdosCall_args+16)(R11), DX
	MOVQ	(zdosCall_args+24)(R11), CX
	MOVQ	(zdosCall_args+32)(R11), R8
	MOVQ	(zdosCall_args+40)(R11), R9
	MOVQ	zdosCall_fn(R11), R11
	XORL	AX, AX // no vector registers (variadic functions)
	CALL	R11
	MOVQ	16(SP), R11
	MOVQ	AX, zdosCall_r(R11)
	ADDQ	$24, SP
	RET

// A new thread's start: the m in CX
TEXT runtime·tstart_zdos(SB),NOSPLIT|NOFRAME,$0
	ANDQ	$~15, SP
	SUBQ	$16, SP
	MOVQ	CX, 0(SP)
	LEAQ	m_tls(CX), DI
	CALL	runtime·settls(SB)
	MOVQ	0(SP), CX
	MOVQ	m_g0(CX), DX
	MOVQ	CX, g_m(DX)
	get_tls(BX)
	MOVQ	DX, g(BX)
	CLD
	CALL	runtime·mstart(SB)
	// mstart returned: the thread ends
	MOVQ	$0, CX
	MOVQ	runtime·zdosThreads(SB), AX
	MOVQ	const_zdosThreadsExit(AX), AX
	ANDQ	$~15, SP
	SUBQ	$32, SP
	CALL	AX
	INT	$3

// The program's signal handler: the signal in CX
TEXT runtime·sigtramp_zdos(SB),NOSPLIT|NOFRAME,$0
	MOVL	$1, AX
	SHLL	CX, AX
	LOCK
	ORL	AX, runtime·zdosSigs(SB)
	SUBQ	$40, SP
	LEAQ	runtime·zdosSigs(SB), CX
	MOVL	$1, DX
	MOVL	$1, R8
	MOVQ	runtime·zdosThreads(SB), AX
	MOVQ	const_zdosThreadsFutexWake(AX), AX
	CALL	AX
	ADDQ	$40, SP
	RET

// faulttramp_zdos is the ZDOS abi.FaultHandler (gsignal stack):
// context in CX, result in AX.
// It keeps the Windows x64 callee-saved registers.
TEXT runtime·faulttramp_zdos(SB),NOSPLIT|NOFRAME,$0
	PUSHQ	BX
	PUSHQ	BP
	PUSHQ	DI
	PUSHQ	SI
	PUSHQ	R12
	PUSHQ	R13
	PUSHQ	R14
	PUSHQ	R15
	SUBQ	$184, SP
	MOVUPS	X6, 24(SP)
	MOVUPS	X7, 40(SP)
	MOVUPS	X8, 56(SP)
	MOVUPS	X9, 72(SP)
	MOVUPS	X10, 88(SP)
	MOVUPS	X11, 104(SP)
	MOVUPS	X12, 120(SP)
	MOVUPS	X13, 136(SP)
	MOVUPS	X14, 152(SP)
	MOVUPS	X15, 168(SP)
	MOVQ	CX, 0(SP)
	get_tls(R12)
	MOVQ	g(R12), AX
	MOVQ	AX, 8(SP)
	// Context signal (vector 256): run as gsignal, owner of this stack:
	CMPQ	136(CX), $256
	JEQ	signal
	CALL	runtime·zdosFault(SB)
	MOVBLZX	16(SP), AX
	JMP	back
signal:
	MOVL	$0, AX
	MOVQ	8(SP), BX
	TESTQ	BX, BX
	JZ	back
	MOVQ	g_m(BX), BX
	MOVQ	m_gsignal(BX), BX
	MOVQ	BX, g(R12)
	CALL	runtime·zdosContextSignal(SB)
	get_tls(R12)
	MOVQ	8(SP), BX
	MOVQ	BX, g(R12)
	MOVBLZX	16(SP), AX
back:
	MOVUPS	24(SP), X6
	MOVUPS	40(SP), X7
	MOVUPS	56(SP), X8
	MOVUPS	72(SP), X9
	MOVUPS	88(SP), X10
	MOVUPS	104(SP), X11
	MOVUPS	120(SP), X12
	MOVUPS	136(SP), X13
	MOVUPS	152(SP), X14
	MOVUPS	168(SP), X15
	ADDQ	$184, SP
	POPQ	R15
	POPQ	R14
	POPQ	R13
	POPQ	R12
	POPQ	SI
	POPQ	DI
	POPQ	BP
	POPQ	BX
	RET
