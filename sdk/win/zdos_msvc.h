/* Microsoft's compiler's keywords and built-ins Windows code takes for
   granted (clang's equivalents); windows.h includes it first */
#pragma once
#pragma GCC system_header
#include "sal.h"
/* __stdcall: WINAPI's convention (Microsoft's on x86_64, stdcall on
   x86), in every file, windows.h included or not: else clang takes it
   as its keyword, ignored on x86_64, and a lexer's methods (Lexilla's
   SCI_METHOD) and their callers differ. The others: the C library's
   (this one's) */
#ifndef __stdcall
#if defined(__x86_64__)
#define __stdcall __attribute__((ms_abi))
#elif defined(__i386__)
#define __stdcall __attribute__((stdcall))
#else
#define __stdcall
#endif
#endif
#ifndef __cdecl
#define __cdecl
#endif
#ifndef __fastcall
#define __fastcall
#endif
#ifndef __thiscall
#define __thiscall
#endif
#ifndef __forceinline
#define __forceinline inline __attribute__((__always_inline__))
#endif
#ifndef __int8
#define __int8 char
#define __int16 short
#define __int32 int
#define __int64 long long
#endif
#define __assume(e) __builtin_assume(e)
#ifndef __debugbreak
#define __debugbreak() __builtin_debugtrap()
#endif
#define __noop(...) ((void)0)
#ifndef _countof
#ifdef __cplusplus
template <typename T, __SIZE_TYPE__ N> char (*zdos_countof(T (&)[N]))[N];
#define _countof(a) (sizeof(*zdos_countof(a)))
#else
#define _countof(a) (sizeof(a) / sizeof((a)[0]))
#endif
#endif
/* Structured exceptions' keywords: CPU faults aren't raised as
   exceptions here (they end the program), so __try's block just runs,
   __except's never, __finally's always after it */
#ifndef __try
#define __try if (1)
#define __except(e) else if (0)
#define __finally
#define __leave
#endif
