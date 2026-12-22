// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

#include "go_asm.h"
#include "textflag.h"

DATA runtime·zdosThreadsName+0(SB)/8, $"threads\x00"
GLOBL runtime·zdosThreadsName(SB), RODATA, $8

// func zdosasm(c *zdosCall): by asmcgocall, on the g0 stack
TEXT runtime·zdosasm(SB),NOSPLIT|NOFRAME,$0
	ADD	$-32, X2
	MOV	X1, 0(X2)
	MOV	S1, 8(X2)
	MOV	A0, S1
	MOV	zdosCall_fn(S1), T1
	MOV	(zdosCall_args+0)(S1), A0
	MOV	(zdosCall_args+8)(S1), A1
	MOV	(zdosCall_args+16)(S1), A2
	MOV	(zdosCall_args+24)(S1), A3
	MOV	(zdosCall_args+32)(S1), A4
	MOV	(zdosCall_args+40)(S1), A5
	MOV	(zdosCall_args+48)(S1), A6
	MOV	(zdosCall_args+56)(S1), A7
	JALR	RA, T1
	MOV	A0, zdosCall_r(S1)
	MOV	zdosCall_errFn(S1), T1
	BEQ	T1, ZERO, done
	JALR	RA, T1
	MOVW	A0, zdosCall_err(S1)
done:
	MOV	0(X2), X1
	MOV	8(X2), S1
	ADD	$32, X2
	RET

// A new thread's start: the m in A0
TEXT runtime·tstart_zdos(SB),NOSPLIT|NOFRAME,$0
	MOV	m_g0(A0), g
	MOV	A0, g_m(g)
	CALL	runtime·save_g(SB)
	CALL	runtime·mstart(SB)
	MOV	$0, A0
	MOV	runtime·zdosThreads(SB), T1
	MOV	const_zdosThreadsExit(T1), T1
	JALR	RA, T1
	EBREAK

// The program's signal handler: the signal in A0
TEXT runtime·sigtramp_zdos(SB),NOSPLIT|NOFRAME,$0
	MOV	$1, A1
	SLL	A0, A1, A1
	MOV	$runtime·zdosSigs(SB), A0
	AMOORW	A1, (A0), ZERO
	MOV	$1, A1
	MOV	$1, A2
	MOV	$runtime·zdosThreads(SB), T1
	MOV	(T1), T1
	MOV	const_zdosThreadsFutexWake(T1), T1
	JALR	ZERO, T1	// it returns to ZDOS

// faulttramp_zdos is the ZDOS abi.FaultHandler (gsignal stack):
// context in A0, result in A0. Its x27 is g only in Go code: one of
// the thread's g0, curg, or gsignal (m from threads->local); else (a
// library's C code, on g0) g0.
// It keeps the LP64D callee-saved registers.
TEXT runtime·faulttramp_zdos(SB),NOSPLIT|NOFRAME,$0
	ADD	$-240, X2
	MOV	X1, 32(X2)
	MOV	X8, 40(X2)
	MOV	X9, 48(X2)
	MOV	X18, 56(X2)
	MOV	X19, 64(X2)
	MOV	X20, 72(X2)
	MOV	X21, 80(X2)
	MOV	X22, 88(X2)
	MOV	X23, 96(X2)
	MOV	X24, 104(X2)
	MOV	X25, 112(X2)
	MOV	X26, 120(X2)
	MOV	g, 128(X2)
	MOVD	F8, 136(X2)
	MOVD	F9, 144(X2)
	MOVD	F18, 152(X2)
	MOVD	F19, 160(X2)
	MOVD	F20, 168(X2)
	MOVD	F21, 176(X2)
	MOVD	F22, 184(X2)
	MOVD	F23, 192(X2)
	MOVD	F24, 200(X2)
	MOVD	F25, 208(X2)
	MOVD	F26, 216(X2)
	MOVD	F27, 224(X2)
	MOV	X10, 8(X2)
	MOV	runtime·zdosThreads(SB), X5
	MOV	const_zdosThreadsLocal(X5), X5
	JALR	RA, X5
	MOV	ZERO, g
	BEQZ	X10, chosen
	MOV	m_g0(X10), g
	MOV	8(X2), X6
	MOV	232(X6), X7
	MOV	m_curg(X10), X6
	BEQ	X7, X6, own
	MOV	m_gsignal(X10), X6
	BNE	X7, X6, chosen
own:
	MOV	X7, g
chosen:
	MOV	8(X2), X10
	MOVWU	4(X10), X5
	MOV	g, 16(X2)
	MOV	ZERO, X10
	BEQZ	g, back
	// Context signal (kind 1): run as gsignal, owner of this stack:
	MOV	$1, X6
	BEQ	X5, X6, signal
	CALL	runtime·zdosFault(SB)
	MOVBU	24(X2), X10
	JMP	back
signal:
	MOV	g_m(g), X5
	MOV	m_gsignal(X5), g
	CALL	runtime·zdosContextSignal(SB)
	MOVBU	24(X2), X10
back:
	MOV	32(X2), X1
	MOV	40(X2), X8
	MOV	48(X2), X9
	MOV	56(X2), X18
	MOV	64(X2), X19
	MOV	72(X2), X20
	MOV	80(X2), X21
	MOV	88(X2), X22
	MOV	96(X2), X23
	MOV	104(X2), X24
	MOV	112(X2), X25
	MOV	120(X2), X26
	MOV	128(X2), g
	MOVD	136(X2), F8
	MOVD	144(X2), F9
	MOVD	152(X2), F18
	MOVD	160(X2), F19
	MOVD	168(X2), F20
	MOVD	176(X2), F21
	MOVD	184(X2), F22
	MOVD	192(X2), F23
	MOVD	200(X2), F24
	MOVD	208(X2), F25
	MOVD	216(X2), F26
	MOVD	224(X2), F27
	ADD	$240, X2
	RET
