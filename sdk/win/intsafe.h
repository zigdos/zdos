/* <intsafe.h>: integer arithmetic and conversions that fail instead of
   overflowing: S_OK, else INTSAFE_E_ARITHMETIC_OVERFLOW and the result
   all ones (UINT_ERROR, -1 for signed: Windows' *_ERROR). Inline, by
   the compiler's overflow checks. */
#pragma once
#pragma GCC system_header
#ifndef DWORD_MAX
#define DWORD_MAX 0xffffffffUL
#endif
#define BYTE_MAX 0xff
#define WORD_MAX 0xffff
#define DWORDLONG_MAX 0xffffffffffffffffULL
#define ULONGLONG_MAX 0xffffffffffffffffULL
#define LONGLONG_MAX 9223372036854775807LL
#define SIZE_T_MAX SIZE_MAX
#include "windows.h"
#ifdef __cplusplus
extern "C" {
#endif
#define INTSAFE_E_ARITHMETIC_OVERFLOW ((HRESULT)0x80070216L)
#define INT_ERROR (-1)
#define UINT_ERROR 0xffffffffU
#define LONG_ERROR (-1L)
#define ULONG_ERROR 0xffffffffUL
#define DWORD_ERROR 0xffffffffUL
#define SIZET_ERROR ((size_t)-1)
#define ULONGLONG_ERROR 0xffffffffffffffffULL
#define LONGLONG_ERROR (-1LL)
#define SHORT_ERROR (-1)
#define USHORT_ERROR 0xffff
#define BYTE_ERROR 0xff

/* name(a, b, out) for + - * in type T */
#define ZDOS_INTSAFE_OP(name, T, op)                                                    \
    static inline HRESULT name(T a, T b, T *out) {                                      \
        if (__builtin_##op##_overflow(a, b, out)) { *out = (T)-1; return INTSAFE_E_ARITHMETIC_OVERFLOW; } \
        return S_OK;                                                                    \
    }
#define ZDOS_INTSAFE_OPS(P, T) ZDOS_INTSAFE_OP(P##Add, T, add) ZDOS_INTSAFE_OP(P##Sub, T, sub) ZDOS_INTSAFE_OP(P##Mult, T, mul)
ZDOS_INTSAFE_OPS(Int, INT)
ZDOS_INTSAFE_OPS(UInt, UINT)
ZDOS_INTSAFE_OPS(Long, LONG)
ZDOS_INTSAFE_OPS(ULong, ULONG)
ZDOS_INTSAFE_OPS(DWord, DWORD)
ZDOS_INTSAFE_OPS(Short, SHORT)
ZDOS_INTSAFE_OPS(UShort, USHORT)
ZDOS_INTSAFE_OPS(Word, WORD)
ZDOS_INTSAFE_OPS(Byte, BYTE)
ZDOS_INTSAFE_OPS(SizeT, size_t)
ZDOS_INTSAFE_OPS(SIZET, SIZE_T)
ZDOS_INTSAFE_OPS(LongLong, LONGLONG)
ZDOS_INTSAFE_OPS(ULongLong, ULONGLONG)
ZDOS_INTSAFE_OPS(DWordLong, DWORDLONG)
ZDOS_INTSAFE_OPS(IntPtr, INT_PTR)
ZDOS_INTSAFE_OPS(UIntPtr, UINT_PTR)
ZDOS_INTSAFE_OPS(LongPtr, LONG_PTR)
ZDOS_INTSAFE_OPS(ULongPtr, ULONG_PTR)
ZDOS_INTSAFE_OPS(DWordPtr, DWORD_PTR)
ZDOS_INTSAFE_OPS(PtrdiffT, ptrdiff_t)

/* FromToTo(v, out): v in To's range */
#define ZDOS_INTSAFE_TO(name, F, T)                                                     \
    static inline HRESULT name(F v, T *out) {                                           \
        if (__builtin_add_overflow(v, 0, out)) { *out = (T)-1; return INTSAFE_E_ARITHMETIC_OVERFLOW; } \
        return S_OK;                                                                    \
    }
ZDOS_INTSAFE_TO(IntToUInt, INT, UINT)
ZDOS_INTSAFE_TO(IntToULong, INT, ULONG)
ZDOS_INTSAFE_TO(IntToDWord, INT, DWORD)
ZDOS_INTSAFE_TO(IntToSizeT, INT, size_t)
ZDOS_INTSAFE_TO(IntToShort, INT, SHORT)
ZDOS_INTSAFE_TO(IntToUShort, INT, USHORT)
ZDOS_INTSAFE_TO(IntToWord, INT, WORD)
ZDOS_INTSAFE_TO(IntToByte, INT, BYTE)
ZDOS_INTSAFE_TO(IntToChar, INT, CHAR)
ZDOS_INTSAFE_TO(UIntToInt, UINT, INT)
ZDOS_INTSAFE_TO(UIntToLong, UINT, LONG)
ZDOS_INTSAFE_TO(UIntToShort, UINT, SHORT)
ZDOS_INTSAFE_TO(UIntToUShort, UINT, USHORT)
ZDOS_INTSAFE_TO(UIntToByte, UINT, BYTE)
ZDOS_INTSAFE_TO(LongToInt, LONG, INT)
ZDOS_INTSAFE_TO(LongToUInt, LONG, UINT)
ZDOS_INTSAFE_TO(LongToULong, LONG, ULONG)
ZDOS_INTSAFE_TO(LongToDWord, LONG, DWORD)
ZDOS_INTSAFE_TO(LongToSizeT, LONG, size_t)
ZDOS_INTSAFE_TO(ULongToInt, ULONG, INT)
ZDOS_INTSAFE_TO(ULongToLong, ULONG, LONG)
ZDOS_INTSAFE_TO(ULongToUInt, ULONG, UINT)
ZDOS_INTSAFE_TO(ULongToUShort, ULONG, USHORT)
ZDOS_INTSAFE_TO(DWordToInt, DWORD, INT)
ZDOS_INTSAFE_TO(DWordToLong, DWORD, LONG)
ZDOS_INTSAFE_TO(DWordToUShort, DWORD, USHORT)
ZDOS_INTSAFE_TO(SizeTToInt, size_t, INT)
ZDOS_INTSAFE_TO(SizeTToUInt, size_t, UINT)
ZDOS_INTSAFE_TO(SizeTToLong, size_t, LONG)
ZDOS_INTSAFE_TO(SizeTToULong, size_t, ULONG)
ZDOS_INTSAFE_TO(SizeTToDWord, size_t, DWORD)
ZDOS_INTSAFE_TO(SizeTToUShort, size_t, USHORT)
ZDOS_INTSAFE_TO(SIZETToInt, SIZE_T, INT)
ZDOS_INTSAFE_TO(SIZETToDWord, SIZE_T, DWORD)
ZDOS_INTSAFE_TO(LongLongToInt, LONGLONG, INT)
ZDOS_INTSAFE_TO(LongLongToUInt, LONGLONG, UINT)
ZDOS_INTSAFE_TO(LongLongToLong, LONGLONG, LONG)
ZDOS_INTSAFE_TO(LongLongToDWord, LONGLONG, DWORD)
ZDOS_INTSAFE_TO(LongLongToSizeT, LONGLONG, size_t)
ZDOS_INTSAFE_TO(LongLongToULongLong, LONGLONG, ULONGLONG)
ZDOS_INTSAFE_TO(ULongLongToInt, ULONGLONG, INT)
ZDOS_INTSAFE_TO(ULongLongToUInt, ULONGLONG, UINT)
ZDOS_INTSAFE_TO(ULongLongToLong, ULONGLONG, LONG)
ZDOS_INTSAFE_TO(ULongLongToULong, ULONGLONG, ULONG)
ZDOS_INTSAFE_TO(ULongLongToDWord, ULONGLONG, DWORD)
ZDOS_INTSAFE_TO(ULongLongToSizeT, ULONGLONG, size_t)
ZDOS_INTSAFE_TO(ULongLongToLongLong, ULONGLONG, LONGLONG)
ZDOS_INTSAFE_TO(IntPtrToInt, INT_PTR, INT)
ZDOS_INTSAFE_TO(IntPtrToUInt, INT_PTR, UINT)
ZDOS_INTSAFE_TO(UIntPtrToInt, UINT_PTR, INT)
ZDOS_INTSAFE_TO(UIntPtrToUInt, UINT_PTR, UINT)
ZDOS_INTSAFE_TO(LongPtrToInt, LONG_PTR, INT)
ZDOS_INTSAFE_TO(LongPtrToUInt, LONG_PTR, UINT)
ZDOS_INTSAFE_TO(LongPtrToLong, LONG_PTR, LONG)
ZDOS_INTSAFE_TO(LongPtrToDWord, LONG_PTR, DWORD)
ZDOS_INTSAFE_TO(ULongPtrToInt, ULONG_PTR, INT)
ZDOS_INTSAFE_TO(ULongPtrToUInt, ULONG_PTR, UINT)
ZDOS_INTSAFE_TO(ULongPtrToULong, ULONG_PTR, ULONG)
ZDOS_INTSAFE_TO(ULongPtrToDWord, ULONG_PTR, DWORD)
ZDOS_INTSAFE_TO(DWordPtrToDWord, DWORD_PTR, DWORD)
ZDOS_INTSAFE_TO(DWordPtrToInt, DWORD_PTR, INT)
ZDOS_INTSAFE_TO(PtrdiffTToInt, ptrdiff_t, INT)
ZDOS_INTSAFE_TO(PtrdiffTToUInt, ptrdiff_t, UINT)
ZDOS_INTSAFE_TO(PtrdiffTToDWord, ptrdiff_t, DWORD)
#undef ZDOS_INTSAFE_OP
#undef ZDOS_INTSAFE_OPS
#undef ZDOS_INTSAFE_TO
#ifdef __cplusplus
}
#endif
