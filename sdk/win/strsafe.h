/* <strsafe.h>: string functions bounded by the destination's size, in
   characters (Cch) or bytes (Cb), always terminated; S_OK, else
   STRSAFE_E_INSUFFICIENT_BUFFER (the result cut) or
   STRSAFE_E_INVALID_PARAMETER. Inline, as Windows' header; printf's
   are Microsoft's (%s the function's own width: _vsnwprintf).
   Windows' header also turns strcpy ... into errors: not here. */
#pragma once
#pragma GCC system_header
#include "windows.h"
#include "zdos_mscrt.h"
#ifndef RC_INVOKED
#include <string.h>
#endif
#ifdef __cplusplus
extern "C" {
#endif
#define STRSAFE_MAX_CCH 2147483647
#define STRSAFE_E_INSUFFICIENT_BUFFER ((HRESULT)0x8007007AL)
#define STRSAFE_E_INVALID_PARAMETER ((HRESULT)0x80070057L)
#define STRSAFE_E_END_OF_FILE ((HRESULT)0x80070026L)
#define STRSAFE_IGNORE_NULLS 0x00000100
#define STRSAFE_FILL_BEHIND_NULL 0x00000200
#define STRSAFE_FILL_ON_FAILURE 0x00000400
#define STRSAFE_NULL_ON_FAILURE 0x00000800
#define STRSAFE_NO_TRUNCATION 0x00001000
#define STRSAFE_FILL_BYTE(x) ((unsigned long)((x) & 0xFF))
#define STRSAFE_FAILURE_BYTE(x) ((unsigned long)((x) & 0xFF))
typedef char *STRSAFE_LPSTR;
typedef const char *STRSAFE_LPCSTR;
typedef WCHAR *STRSAFE_LPWSTR;
typedef const WCHAR *STRSAFE_LPCWSTR;

/* One set for each width (A: char, W: WCHAR) */
#define ZDOS_STRSAFE(S, T)                                                                                      \
    static inline size_t zdos_ss_len##S(const T *s, size_t max) { size_t n = 0; while (n < max && s[n]) ++n; return n; } \
    /* the end: done, the result's end and what is left, the flags' fills */                                    \
    static inline HRESULT zdos_ss_end##S(T *d, size_t cch, size_t n, HRESULT hr, T **end, size_t *left, DWORD fl) { \
        if (FAILED(hr) && cch) {                                                                                \
            if (fl & STRSAFE_NO_TRUNCATION) n = 0;                                                              \
            if (fl & (STRSAFE_NULL_ON_FAILURE | STRSAFE_NO_TRUNCATION)) d[n] = 0;                               \
            else if (fl & STRSAFE_FILL_ON_FAILURE) { memset(d, (int)(fl & 0xFF), cch * sizeof(T)); d[cch - 1] = 0; n = cch - 1; } \
        } else if (SUCCEEDED(hr) && (fl & STRSAFE_FILL_BEHIND_NULL) && n + 1 < cch)                              \
            memset(d + n + 1, (int)(fl & 0xFF), (cch - n - 1) * sizeof(T));                                     \
        if (end) *end = d + n;                                                                                  \
        if (left) *left = cch - n;                                                                              \
        return hr;                                                                                              \
    }                                                                                                           \
    static inline HRESULT StringCchCopyNEx##S(T *d, size_t cch, const T *s, size_t max, T **end, size_t *left, DWORD fl) { \
        if (!d || cch == 0 || cch > STRSAFE_MAX_CCH) return STRSAFE_E_INVALID_PARAMETER;                         \
        static const T empty[1] = {0};                                                                          \
        if (!s) s = empty;                                                                                      \
        size_t n = 0;                                                                                           \
        while (n < max && s[n] && n + 1 < cch) { d[n] = s[n]; ++n; }                                            \
        d[n] = 0;                                                                                               \
        HRESULT hr = n < max && s[n] ? STRSAFE_E_INSUFFICIENT_BUFFER : S_OK;                                    \
        return zdos_ss_end##S(d, cch, n, hr, end, left, fl);                                                   \
    }                                                                                                           \
    static inline HRESULT StringCchCopyN##S(T *d, size_t cch, const T *s, size_t max) { return StringCchCopyNEx##S(d, cch, s, max, 0, 0, 0); } \
    static inline HRESULT StringCchCopy##S(T *d, size_t cch, const T *s) { return StringCchCopyNEx##S(d, cch, s, STRSAFE_MAX_CCH, 0, 0, 0); } \
    static inline HRESULT StringCchCopyEx##S(T *d, size_t cch, const T *s, T **end, size_t *left, DWORD fl) { return StringCchCopyNEx##S(d, cch, s, STRSAFE_MAX_CCH, end, left, fl); } \
    static inline HRESULT StringCchCatNEx##S(T *d, size_t cch, const T *s, size_t max, T **end, size_t *left, DWORD fl) { \
        if (!d || cch == 0 || cch > STRSAFE_MAX_CCH) return STRSAFE_E_INVALID_PARAMETER;                         \
        size_t have = zdos_ss_len##S(d, cch);                                                                   \
        if (have == cch) return STRSAFE_E_INVALID_PARAMETER;                                                    \
        HRESULT hr = StringCchCopyNEx##S(d + have, cch - have, s, max, end, left, fl & ~(DWORD)(STRSAFE_FILL_ON_FAILURE | STRSAFE_NULL_ON_FAILURE | STRSAFE_NO_TRUNCATION)); \
        if (FAILED(hr) && (fl & STRSAFE_NO_TRUNCATION)) d[have] = 0;                                            \
        return hr;                                                                                              \
    }                                                                                                           \
    static inline HRESULT StringCchCatN##S(T *d, size_t cch, const T *s, size_t max) { return StringCchCatNEx##S(d, cch, s, max, 0, 0, 0); } \
    static inline HRESULT StringCchCat##S(T *d, size_t cch, const T *s) { return StringCchCatNEx##S(d, cch, s, STRSAFE_MAX_CCH, 0, 0, 0); } \
    static inline HRESULT StringCchCatEx##S(T *d, size_t cch, const T *s, T **end, size_t *left, DWORD fl) { return StringCchCatNEx##S(d, cch, s, STRSAFE_MAX_CCH, end, left, fl); } \
    static inline HRESULT StringCchLength##S(const T *s, size_t max, size_t *len) {                             \
        if (!s || max > STRSAFE_MAX_CCH) { if (len) *len = 0; return STRSAFE_E_INVALID_PARAMETER; }            \
        size_t n = zdos_ss_len##S(s, max);                                                                      \
        if (len) *len = n == max ? 0 : n;                                                                       \
        return n == max ? STRSAFE_E_INVALID_PARAMETER : S_OK;                                                   \
    }                                                                                                           \
    static inline HRESULT StringCbCopy##S(T *d, size_t cb, const T *s) { return StringCchCopy##S(d, cb / sizeof(T), s); } \
    static inline HRESULT StringCbCopyN##S(T *d, size_t cb, const T *s, size_t cbmax) { return StringCchCopyN##S(d, cb / sizeof(T), s, cbmax / sizeof(T)); } \
    static inline HRESULT StringCbCopyEx##S(T *d, size_t cb, const T *s, T **end, size_t *left, DWORD fl) {      \
        size_t l = 0; HRESULT hr = StringCchCopyEx##S(d, cb / sizeof(T), s, end, &l, fl); if (left) *left = l * sizeof(T); return hr; } \
    static inline HRESULT StringCbCat##S(T *d, size_t cb, const T *s) { return StringCchCat##S(d, cb / sizeof(T), s); } \
    static inline HRESULT StringCbCatN##S(T *d, size_t cb, const T *s, size_t cbmax) { return StringCchCatN##S(d, cb / sizeof(T), s, cbmax / sizeof(T)); } \
    static inline HRESULT StringCbCatEx##S(T *d, size_t cb, const T *s, T **end, size_t *left, DWORD fl) {       \
        size_t l = 0; HRESULT hr = StringCchCatEx##S(d, cb / sizeof(T), s, end, &l, fl); if (left) *left = l * sizeof(T); return hr; } \
    static inline HRESULT StringCbLength##S(const T *s, size_t cbmax, size_t *cb) {                             \
        size_t n = 0; HRESULT hr = StringCchLength##S(s, cbmax / sizeof(T), &n); if (cb) *cb = n * sizeof(T); return hr; }

ZDOS_STRSAFE(A, char)
ZDOS_STRSAFE(W, WCHAR)

/* printf's: Microsoft's formatting, cut to the destination */
#define ZDOS_STRSAFE_PRINTF(S, T, vfn)                                                                          \
    static inline HRESULT StringCchVPrintfEx##S(T *d, size_t cch, T **end, size_t *left, DWORD fl, const T *f, va_list ap) { \
        if (!d || cch == 0 || cch > STRSAFE_MAX_CCH) return STRSAFE_E_INVALID_PARAMETER;                         \
        int r = vfn(d, cch, f, ap);                                                                             \
        size_t n = r < 0 ? zdos_ss_len##S(d, cch) : (size_t)r;                                                  \
        return zdos_ss_end##S(d, cch, n, r < 0 ? STRSAFE_E_INSUFFICIENT_BUFFER : S_OK, end, left, fl);          \
    }                                                                                                           \
    static inline HRESULT StringCchVPrintf##S(T *d, size_t cch, const T *f, va_list ap) { return StringCchVPrintfEx##S(d, cch, 0, 0, 0, f, ap); } \
    static inline HRESULT StringCchPrintf##S(T *d, size_t cch, const T *f, ...) {                               \
        va_list ap; va_start(ap, f); HRESULT hr = StringCchVPrintfEx##S(d, cch, 0, 0, 0, f, ap); va_end(ap); return hr; } \
    static inline HRESULT StringCchPrintfEx##S(T *d, size_t cch, T **end, size_t *left, DWORD fl, const T *f, ...) { \
        va_list ap; va_start(ap, f); HRESULT hr = StringCchVPrintfEx##S(d, cch, end, left, fl, f, ap); va_end(ap); return hr; } \
    static inline HRESULT StringCbVPrintf##S(T *d, size_t cb, const T *f, va_list ap) { return StringCchVPrintfEx##S(d, cb / sizeof(T), 0, 0, 0, f, ap); } \
    static inline HRESULT StringCbPrintf##S(T *d, size_t cb, const T *f, ...) {                                 \
        va_list ap; va_start(ap, f); HRESULT hr = StringCchVPrintfEx##S(d, cb / sizeof(T), 0, 0, 0, f, ap); va_end(ap); return hr; } \
    static inline HRESULT StringCbPrintfEx##S(T *d, size_t cb, T **end, size_t *left, DWORD fl, const T *f, ...) { \
        va_list ap; va_start(ap, f); size_t l = 0;                                                              \
        HRESULT hr = StringCchVPrintfEx##S(d, cb / sizeof(T), end, &l, fl, f, ap); va_end(ap);                  \
        if (left) *left = l * sizeof(T); return hr; }

ZDOS_STRSAFE_PRINTF(A, char, _vsnprintf)
#if __SIZEOF_WCHAR_T__ == 2
ZDOS_STRSAFE_PRINTF(W, WCHAR, _vsnwprintf)
#endif

#ifdef UNICODE
#define ZDOS_SS(n) n##W
#else
#define ZDOS_SS(n) n##A
#endif
#define StringCchCopy ZDOS_SS(StringCchCopy)
#define StringCchCopyEx ZDOS_SS(StringCchCopyEx)
#define StringCchCopyN ZDOS_SS(StringCchCopyN)
#define StringCchCopyNEx ZDOS_SS(StringCchCopyNEx)
#define StringCchCat ZDOS_SS(StringCchCat)
#define StringCchCatEx ZDOS_SS(StringCchCatEx)
#define StringCchCatN ZDOS_SS(StringCchCatN)
#define StringCchCatNEx ZDOS_SS(StringCchCatNEx)
#define StringCchLength ZDOS_SS(StringCchLength)
#define StringCchPrintf ZDOS_SS(StringCchPrintf)
#define StringCchPrintfEx ZDOS_SS(StringCchPrintfEx)
#define StringCchVPrintf ZDOS_SS(StringCchVPrintf)
#define StringCchVPrintfEx ZDOS_SS(StringCchVPrintfEx)
#define StringCbCopy ZDOS_SS(StringCbCopy)
#define StringCbCopyEx ZDOS_SS(StringCbCopyEx)
#define StringCbCopyN ZDOS_SS(StringCbCopyN)
#define StringCbCat ZDOS_SS(StringCbCat)
#define StringCbCatEx ZDOS_SS(StringCbCatEx)
#define StringCbCatN ZDOS_SS(StringCbCatN)
#define StringCbLength ZDOS_SS(StringCbLength)
#define StringCbPrintf ZDOS_SS(StringCbPrintf)
#define StringCbPrintfEx ZDOS_SS(StringCbPrintfEx)
#define StringCbVPrintf ZDOS_SS(StringCbVPrintf)
#ifdef __cplusplus
}
#endif
