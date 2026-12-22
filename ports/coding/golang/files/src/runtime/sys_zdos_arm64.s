// Copyright 2026 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

#include "go_asm.h"
#include "go_tls.h"
#include "textflag.h"

DATA runtime·zdosThreadsName+0(SB)/8, $"threads\x00"
GLOBL runtime·zdosThreadsName(SB), RODATA, $8

// func zdosasm(c *zdosCall): by asmcgocall, on the g0 stack
TEXT runtime·zdosasm(SB),NOSPLIT|NOFRAME,$0
	STP.W	(R29, R30), -32(RSP)
	STP	(R19, R20), 16(RSP)
	MOVD	RSP, R29
	MOVD	R0, R19
	MOVD	zdosCall_fn(R19), R9
	LDP	(zdosCall_args+0)(R19), (R0, R1)
	LDP	(zdosCall_args+16)(R19), (R2, R3)
	LDP	(zdosCall_args+32)(R19), (R4, R5)
	LDP	(zdosCall_args+48)(R19), (R6, R7)
	BL	(R9)
	MOVD	R0, zdosCall_r(R19)
	MOVD	zdosCall_errFn(R19), R9
	CBZ	R9, done
	BL	(R9)
	MOVW	R0, zdosCall_err(R19)
done:
	LDP	16(RSP), (R19, R20)
	LDP.P	32(RSP), (R29, R30)
	RET

// A new thread's start: the m in R0
TEXT runtime·tstart_zdos(SB),NOSPLIT|NOFRAME,$0
	MOVD	m_g0(R0), g
	MOVD	R0, g_m(g)
	BL	runtime·save_g(SB)
	BL	runtime·mstart(SB)
	MOVD	$0, R0
	MOVD	runtime·zdosThreads(SB), R9
	MOVD	const_zdosThreadsExit(R9), R9
	BL	(R9)
	BRK

// The program's signal handler: the signal in R0
TEXT runtime·sigtramp_zdos(SB),NOSPLIT|NOFRAME,$0
	MOVD	$1, R1
	LSLW	R0, R1, R1
	MOVD	$runtime·zdosSigs(SB), R0
again:
	LDAXRW	(R0), R2
	ORRW	R1, R2, R2
	STLXRW	R2, (R0), R3
	CBNZ	R3, again
	MOVD	$1, R1
	MOVD	$1, R2
	MOVD	$runtime·zdosThreads(SB), R9
	MOVD	(R9), R9
	MOVD	const_zdosThreadsFutexWake(R9), R9
	B	(R9)	// it returns to ZDOS

// faulttramp_zdos is the ZDOS abi.FaultHandler (gsignal stack):
// context in R0, result in R0. Its x28 is g only in Go code: one of
// the thread's g0, curg, or gsignal (m from threads->local); else (a
// library's C code, on g0) g0.
// It keeps the AAPCS64 callee-saved registers.
TEXT runtime·faulttramp_zdos(SB),NOSPLIT|NOFRAME,$0
	SUB	$192, RSP
	STP	(R19, R20), 32(RSP)
	STP	(R21, R22), 48(RSP)
	STP	(R23, R24), 64(RSP)
	STP	(R25, R26), 80(RSP)
	STP	(R27, g), 96(RSP)
	STP	(R29, R30), 112(RSP)
	FSTPD	(F8, F9), 128(RSP)
	FSTPD	(F10, F11), 144(RSP)
	FSTPD	(F12, F13), 160(RSP)
	FSTPD	(F14, F15), 176(RSP)
	MOVD	R0, 8(RSP)
	MOVD	runtime·zdosThreads(SB), R9
	MOVD	const_zdosThreadsLocal(R9), R9
	BL	(R9)
	MOVD	$0, g
	CBZ	R0, chosen
	MOVD	m_g0(R0), g
	MOVD	8(RSP), R2
	MOVD	240(R2), R3
	MOVD	m_curg(R0), R4
	CMP	R3, R4
	BEQ	own
	MOVD	m_gsignal(R0), R4
	CMP	R3, R4
	BNE	chosen
own:
	MOVD	R3, g
chosen:
	MOVD	8(RSP), R0
	MOVWU	4(R0), R1
	MOVD	g, 16(RSP)
	MOVD	$0, R0
	CBZ	g, back
	// Context signal (kind 1): run as gsignal, owner of this stack:
	CMPW	$1, R1
	BEQ	signal
	CALL	runtime·zdosFault(SB)
	MOVBU	24(RSP), R0
	B	back
signal:
	MOVD	g_m(g), R1
	MOVD	m_gsignal(R1), g
	CALL	runtime·zdosContextSignal(SB)
	MOVBU	24(RSP), R0
back:
	LDP	32(RSP), (R19, R20)
	LDP	48(RSP), (R21, R22)
	LDP	64(RSP), (R23, R24)
	LDP	80(RSP), (R25, R26)
	LDP	96(RSP), (R27, g)
	LDP	112(RSP), (R29, R30)
	FLDPD	128(RSP), (F8, F9)
	FLDPD	144(RSP), (F10, F11)
	FLDPD	160(RSP), (F12, F13)
	FLDPD	176(RSP), (F14, F15)
	ADD	$192, RSP
	RET
