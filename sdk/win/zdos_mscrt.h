/* Microsoft's C runtime's functions Windows programs call by these
   names (in its stdio.h, string.h and wchar.h there): formatting
   with Windows' %s (the function's own width; %hs narrow, %ls wide),
   at most count units with the terminator, -1 if it didn't fit;
   _scwprintf ...: the units a result takes.
   In the C library (zdos_wsprintf.c). */
#pragma once
#pragma GCC system_header
#ifndef RC_INVOKED
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <ctype.h>
#include <errno.h>
#include <limits.h>
#include <wchar.h>
#include <wctype.h>
#include <stdio.h>
#endif
#ifdef __cplusplus
extern "C" {
#endif
#if __SIZEOF_WCHAR_T__ == 2 /* the wide ones: 16-bit (-fshort-wchar) */
int _snwprintf(wchar_t *out, size_t count, const wchar_t *format, ...);
int _vsnwprintf(wchar_t *out, size_t count, const wchar_t *format, va_list ap);
int _scwprintf(const wchar_t *format, ...);
int _vscwprintf(const wchar_t *format, va_list ap);
#endif
int _snprintf(char *out, size_t count, const char *format, ...);
int _vsnprintf(char *out, size_t count, const char *format, va_list ap);
int _vscprintf(const char *format, va_list ap);

/* STRINGS by Microsoft's names: case-insensitive, duplicated, cased */
static inline int _stricmp(const char *a, const char *b) { return strcasecmp(a, b); }
static inline int _strnicmp(const char *a, const char *b, size_t n) { return strncasecmp(a, b, n); }
static inline int _stricoll(const char *a, const char *b) { return strcasecmp(a, b); }
static inline int _strcmpi(const char *a, const char *b) { return strcasecmp(a, b); }
static inline char *_strdup(const char *s) { return strdup(s); }
static inline char *_strlwr(char *s) { for (char *p = s; *p; ++p) *p = (char)tolower((unsigned char)*p); return s; }
static inline char *_strupr(char *s) { for (char *p = s; *p; ++p) *p = (char)toupper((unsigned char)*p); return s; }
static inline char *_strrev(char *s) { size_t n = strlen(s); for (size_t i = 0; i < n / 2; ++i) { char t = s[i]; s[i] = s[n - 1 - i]; s[n - 1 - i] = t; } return s; }
static inline long long _atoi64(const char *s) { return strtoll(s, 0, 10); }
static inline long long _strtoi64(const char *s, char **e, int b) { return strtoll(s, e, b); }
static inline unsigned long long _strtoui64(const char *s, char **e, int b) { return strtoull(s, e, b); }
/* numbers to text, any base 2 ... 36 */
static inline char *zdos_ms_utoa(unsigned long long v, int neg, char *out, int base) {
    char tmp[72]; int n = 0;
    if (base < 2 || base > 36) { out[0] = 0; return out; }
    do { int d = (int)(v % (unsigned)base); tmp[n++] = (char)(d < 10 ? '0' + d : 'a' + d - 10); v /= (unsigned)base; } while (v);
    int k = 0;
    if (neg) out[k++] = '-';
    while (n) out[k++] = tmp[--n];
    out[k] = 0;
    return out;
}
static inline char *_itoa(int v, char *out, int base) { return zdos_ms_utoa(v < 0 && base == 10 ? 0u - (unsigned)v : (unsigned)v, v < 0 && base == 10, out, base); }
static inline char *_ltoa(long v, char *out, int base) { return zdos_ms_utoa(v < 0 && base == 10 ? 0ul - (unsigned long)v : (unsigned long)v, v < 0 && base == 10, out, base); }
static inline char *_ultoa(unsigned long v, char *out, int base) { return zdos_ms_utoa(v, 0, out, base); }
static inline char *_i64toa(long long v, char *out, int base) { return zdos_ms_utoa(v < 0 && base == 10 ? 0ull - (unsigned long long)v : (unsigned long long)v, v < 0 && base == 10, out, base); }
static inline char *_ui64toa(unsigned long long v, char *out, int base) { return zdos_ms_utoa(v, 0, out, base); }

/* THE BOUNDED ONES (_s): EINVAL, ERANGE (the destination emptied) */
typedef int errno_t;
#define _TRUNCATE ((size_t)-1)
static inline errno_t memcpy_s(void *d, size_t dn, const void *s, size_t n) {
    if (!d) return EINVAL;
    if (!s || dn < n) { memset(d, 0, dn); return s ? ERANGE : EINVAL; }
    memcpy(d, s, n);
    return 0;
}
static inline errno_t memmove_s(void *d, size_t dn, const void *s, size_t n) {
    if (!d || !s) return EINVAL;
    if (dn < n) return ERANGE;
    memmove(d, s, n);
    return 0;
}
#define ZDOS_MS_STR_S(T, S, len)                                                                         \
    static inline errno_t S##ncpy_s(T *d, size_t dn, const T *s, size_t n) {                             \
        if (!d || dn == 0) return EINVAL;                                                                \
        if (!s) { d[0] = 0; return EINVAL; }                                                             \
        size_t k = 0;                                                                                    \
        while (k < n && s[k] && k + 1 < dn) { d[k] = s[k]; ++k; }                                        \
        if (k < n && s[k] && n != _TRUNCATE) { d[0] = 0; return ERANGE; }                                \
        d[k] = 0;                                                                                        \
        return k < n && s[k] ? 80 /* STRUNCATE */ : 0;                                                    \
    }                                                                                                    \
    static inline errno_t S##cpy_s(T *d, size_t dn, const T *s) { return S##ncpy_s(d, dn, s, (size_t)-2); } \
    static inline errno_t S##cat_s(T *d, size_t dn, const T *s) {                                        \
        if (!d || dn == 0) return EINVAL;                                                                \
        size_t have = 0;                                                                                 \
        while (have < dn && d[have]) ++have;                                                             \
        if (have == dn) { d[0] = 0; return EINVAL; }                                                     \
        errno_t r = S##cpy_s(d + have, dn - have, s);                                                    \
        if (r) d[0] = 0;                                                                                 \
        return r;                                                                                        \
    }                                                                                                    \
    static inline errno_t S##ncat_s(T *d, size_t dn, const T *s, size_t n) {                             \
        if (!d || dn == 0) return EINVAL;                                                                \
        size_t have = 0;                                                                                 \
        while (have < dn && d[have]) ++have;                                                             \
        if (have == dn) { d[0] = 0; return EINVAL; }                                                     \
        return S##ncpy_s(d + have, dn - have, s, n);                                                     \
    }
ZDOS_MS_STR_S(char, str, strlen)
#if __SIZEOF_WCHAR_T__ == 2
ZDOS_MS_STR_S(wchar_t, wcs, wcslen)
static inline wchar_t *_wcsdup(const wchar_t *s) {
    size_t n = (wcslen(s) + 1) * sizeof(wchar_t);
    wchar_t *d = (wchar_t *)malloc(n);
    if (d) memcpy(d, s, n);
    return d;
}
static inline wchar_t *_wcslwr(wchar_t *s) { for (wchar_t *p = s; *p; ++p) if (*p < 128) *p = (wchar_t)tolower(*p); return s; }
static inline wchar_t *_wcsupr(wchar_t *s) { for (wchar_t *p = s; *p; ++p) if (*p < 128) *p = (wchar_t)toupper(*p); return s; }
static inline long _wtol(const wchar_t *s) { return wcstol(s, 0, 10); }
static inline int _wtoi(const wchar_t *s) { return (int)wcstol(s, 0, 10); }
static inline long long _wtoi64(const wchar_t *s) { return wcstoll(s, 0, 10); }
static inline double _wtof(const wchar_t *s) { return wcstod(s, 0); }
static inline long long _wcstoi64(const wchar_t *s, wchar_t **e, int b) { return wcstoll(s, e, b); }
static inline unsigned long long _wcstoui64(const wchar_t *s, wchar_t **e, int b) { return wcstoull(s, e, b); }
#define ZDOS_MS_TOW(name, T, conv)                                          \
    static inline wchar_t *name(T v, wchar_t *out, int base) {              \
        char t[72];                                                         \
        conv(v, t, base);                                                   \
        size_t i = 0;                                                       \
        for (; t[i]; ++i) out[i] = (wchar_t)t[i];                           \
        out[i] = 0;                                                         \
        return out;                                                         \
    }
ZDOS_MS_TOW(_itow, int, _itoa)
ZDOS_MS_TOW(_ltow, long, _ltoa)
ZDOS_MS_TOW(_ultow, unsigned long, _ultoa)
ZDOS_MS_TOW(_i64tow, long long, _i64toa)
ZDOS_MS_TOW(_ui64tow, unsigned long long, _ui64toa)
#undef ZDOS_MS_TOW
#endif
#undef ZDOS_MS_STR_S

/* MORE OF MICROSOFT'S RUNTIME */
static inline void _swab(char *from, char *to, int n) {
    for (int i = 0; i + 1 < n; i += 2) { char a = from[i], b = from[i + 1]; to[i] = b; to[i + 1] = a; }
}
static inline size_t strnlen_s(const char *s, size_t max) { return s ? strnlen(s, max) : 0; }
static inline errno_t _strupr_s(char *s, size_t n) { if (!s || strnlen(s, n) == n) return EINVAL; _strupr(s); return 0; }
static inline errno_t _strlwr_s(char *s, size_t n) { if (!s || strnlen(s, n) == n) return EINVAL; _strlwr(s); return 0; }
#if __SIZEOF_WCHAR_T__ == 2
static inline size_t wcsnlen_s(const wchar_t *s, size_t max) { return s ? wcsnlen(s, max) : 0; }
static inline int _wcsicoll(const wchar_t *a, const wchar_t *b) { return _wcsicmp(a, b); }
static inline int _wcsnicoll(const wchar_t *a, const wchar_t *b, size_t n) { return _wcsnicmp(a, b, n); }
static inline int _wcscoll(const wchar_t *a, const wchar_t *b) { return wcscmp(a, b); }
static inline errno_t wmemcpy_s(wchar_t *d, size_t dn, const wchar_t *s, size_t n) { return memcpy_s(d, dn * sizeof(wchar_t), s, n * sizeof(wchar_t)); }
static inline errno_t wmemmove_s(wchar_t *d, size_t dn, const wchar_t *s, size_t n) { return memmove_s(d, dn * sizeof(wchar_t), s, n * sizeof(wchar_t)); }
static inline errno_t _wcsupr_s(wchar_t *s, size_t n) { if (!s || wcsnlen(s, n) == n) return EINVAL; _wcsupr(s); return 0; }
static inline errno_t _wcslwr_s(wchar_t *s, size_t n) { if (!s || wcsnlen(s, n) == n) return EINVAL; _wcslwr(s); return 0; }
static inline wchar_t *_wcsinc(const wchar_t *p) { return (wchar_t *)p + 1; }
static inline wchar_t *_wcsdec(const wchar_t *start, const wchar_t *p) { return p > start ? (wchar_t *)p - 1 : 0; }
static inline unsigned _wcsnextc(const wchar_t *p) { return *p; }
/* locales: the C one only; its name */
static inline wchar_t *_wsetlocale(int cat, const wchar_t *name) { (void)cat; (void)name; static wchar_t c[] = {'C', 0}; return c; }
#endif

/* scanning: the _s forms as the plain ones (their %s, %c and %[ take a
   size after the pointer: not with these) */
#define sscanf_s sscanf
#define swscanf_s swscanf
#define fscanf_s fscanf
/* invalid parameters: reported to the handler (none called here) */
typedef void(__cdecl *_invalid_parameter_handler)(const wchar_t *, const wchar_t *, const wchar_t *, unsigned int, uintptr_t);
static inline _invalid_parameter_handler _set_invalid_parameter_handler(_invalid_parameter_handler h) { (void)h; return 0; }
static inline _invalid_parameter_handler _get_invalid_parameter_handler(void) { return 0; }
#if __SIZEOF_WCHAR_T__ == 2
static inline wchar_t *_wcsrev(wchar_t *s) { size_t n = wcslen(s); for (size_t i = 0; i < n / 2; ++i) { wchar_t t = s[i]; s[i] = s[n - 1 - i]; s[n - 1 - i] = t; } return s; }
#endif

/* max and min: macros in C (as MSVC's stdlib.h has them) */
#ifndef __cplusplus
#ifndef max
#define max(a, b) (((a) > (b)) ? (a) : (b))
#endif
#ifndef min
#define min(a, b) (((a) < (b)) ? (a) : (b))
#endif
#endif
static inline errno_t _itow_s(int v, wchar_t *buf, size_t n, int radix) { if (!buf || n == 0) return 22; char t[40]; _itoa(v, t, radix); size_t i = 0; for (; t[i] && i + 1 < n; ++i) buf[i] = (wchar_t)t[i]; buf[i] = 0; return t[i] ? 34 : 0; }

/* MORE: locales as objects (_create_locale: the C one, whatever the
   name), the formatting _s forms, byte swaps, paths split, wide fopen,
   Microsoft's names without the underscore */
#ifndef _RSIZE_T_DEFINED
#define _RSIZE_T_DEFINED
typedef size_t rsize_t;
#endif
typedef struct zdos_ms_locale { int category; } *_locale_t;
static inline _locale_t _create_locale(int cat, const char *name) { static struct zdos_ms_locale c; (void)name; c.category = cat; return &c; }
static inline void _free_locale(_locale_t l) { (void)l; }
static inline _locale_t _get_current_locale(void) { return _create_locale(0, "C"); }
static inline double _strtod_l(const char *s, char **e, _locale_t l) { (void)l; return strtod(s, e); }
static inline double _atof_l(const char *s, _locale_t l) { (void)l; return strtod(s, 0); }
static inline int strnicmp(const char *a, const char *b, size_t n) { return strncasecmp(a, b, n); }
static inline int stricmp(const char *a, const char *b) { return strcasecmp(a, b); }
static inline char *itoa(int v, char *out, int base) { return _itoa(v, out, base); }
static inline unsigned short _byteswap_ushort(unsigned short v) { return __builtin_bswap16(v); }
static inline uint32_t _byteswap_ulong(uint32_t v) { return __builtin_bswap32(v); }
static inline uint64_t _byteswap_uint64(uint64_t v) { return __builtin_bswap64(v); }
static inline int sprintf_s(char *d, size_t n, const char *f, ...) {
    va_list ap;
    va_start(ap, f);
    int r = d && n ? vsnprintf(d, n, f, ap) : -1;
    va_end(ap);
    return r < 0 || (size_t)r >= n ? -1 : r;
}
static inline int vsprintf_s(char *d, size_t n, const char *f, va_list ap) {
    int r = d && n ? vsnprintf(d, n, f, ap) : -1;
    return r < 0 || (size_t)r >= n ? -1 : r;
}
#if __SIZEOF_WCHAR_T__ == 2
static inline double _wcstod_l(const wchar_t *s, wchar_t **e, _locale_t l) { (void)l; return wcstod(s, e); }
static inline int iswascii(wint_t c) { return c < 0x80; }
static inline int wcsnicmp(const wchar_t *a, const wchar_t *b, size_t n) { return _wcsnicmp(a, b, n); }
static inline int wcsicmp(const wchar_t *a, const wchar_t *b) { return _wcsicmp(a, b); }
/* the arguments (zdos_winmain.c's, Win32 programs') */
extern int __argc;
extern char **__argv;
extern wchar_t **__wargv;
static inline int swprintf_s(wchar_t *d, size_t n, const wchar_t *f, ...) {
    va_list ap;
    va_start(ap, f);
    int r = d && n ? _vsnwprintf(d, n, f, ap) : -1;
    va_end(ap);
    if (r < 0 && d && n) d[n - 1] = 0;
    return r;
}
static inline int vswprintf_s(wchar_t *d, size_t n, const wchar_t *f, va_list ap) {
    int r = d && n ? _vsnwprintf(d, n, f, ap) : -1;
    if (r < 0 && d && n) d[n - 1] = 0;
    return r;
}
static inline int _snwprintf_s(wchar_t *d, size_t n, size_t count, const wchar_t *f, ...) {
    va_list ap;
    va_start(ap, f);
    int r = d && n ? _vsnwprintf(d, count < n ? count + 1 : n, f, ap) : -1;
    va_end(ap);
    if (r < 0 && d && n) d[(count < n ? count : n - 1)] = 0;
    return r;
}
static inline wchar_t *wcstok_s(wchar_t *s, const wchar_t *delim, wchar_t **ctx) { return wcstok(s, delim, ctx); }
/* a UTF-16 name as UTF-8 (the C library's) */
static inline size_t zdos_ms_utf8(const wchar_t *w, char *out, size_t cap) {
    size_t n = 0;
    for (; *w && n + 4 < cap; ++w) {
        unsigned c = *w;
        if (c >= 0xD800 && c < 0xDC00 && w[1] >= 0xDC00 && w[1] < 0xE000) { c = 0x10000 + ((c - 0xD800) << 10) + (w[1] - 0xDC00); ++w; }
        if (c < 0x80) out[n++] = (char)c;
        else if (c < 0x800) { out[n++] = (char)(0xC0 | c >> 6); out[n++] = (char)(0x80 | (c & 0x3F)); }
        else if (c < 0x10000) { out[n++] = (char)(0xE0 | c >> 12); out[n++] = (char)(0x80 | (c >> 6 & 0x3F)); out[n++] = (char)(0x80 | (c & 0x3F)); }
        else { out[n++] = (char)(0xF0 | c >> 18); out[n++] = (char)(0x80 | (c >> 12 & 0x3F)); out[n++] = (char)(0x80 | (c >> 6 & 0x3F)); out[n++] = (char)(0x80 | (c & 0x3F)); }
    }
    out[n] = 0;
    return n;
}
static inline FILE *_wfopen(const wchar_t *name, const wchar_t *mode) {
    char n[1024], m[16];
    zdos_ms_utf8(name, n, sizeof n);
    zdos_ms_utf8(mode, m, sizeof m);
    return fopen(n, m);
}
static inline errno_t _wfopen_s(FILE **f, const wchar_t *name, const wchar_t *mode) {
    if (!f) return EINVAL;
    *f = _wfopen(name, mode);
    return *f ? 0 : errno ? errno : ENOENT;
}
/* "C:\dir\name.ext": its drive, folder, name and extension */
static inline errno_t _wsplitpath_s(const wchar_t *path, wchar_t *drive, size_t dn, wchar_t *dir, size_t dirn, wchar_t *fname, size_t fn, wchar_t *ext, size_t en) {
    if (!path) return EINVAL;
    const wchar_t *p = path;
    const wchar_t *colon = (p[0] && p[1] == L':') ? p + 2 : p;
    const wchar_t *slash = 0, *dot = 0;
    for (const wchar_t *q = colon; *q; ++q) {
        if (*q == L'\\' || *q == L'/') { slash = q; dot = 0; }
        else if (*q == L'.') dot = q;
    }
    const wchar_t *name = slash ? slash + 1 : colon;
    const wchar_t *end = path + wcslen(path);
    if (!dot || dot < name) dot = end;
    struct { wchar_t *d; size_t n; const wchar_t *a, *b; } parts[4] = {
        { drive, dn, p, colon }, { dir, dirn, colon, name }, { fname, fn, name, dot }, { ext, en, dot, end } };
    for (int i = 0; i < 4; ++i) {
        if (!parts[i].d) continue;
        size_t len = (size_t)(parts[i].b - parts[i].a);
        if (len >= parts[i].n) { if (parts[i].n) parts[i].d[0] = 0; return ERANGE; }
        memcpy(parts[i].d, parts[i].a, len * sizeof(wchar_t));
        parts[i].d[len] = 0;
    }
    return 0;
}
#endif

/* the debug heap's macros (crtdbg.h: none of it here) */
#include "crtdbg.h"

#ifdef __cplusplus
}
#endif
/* C++'s overloads for arrays (their size taken from the array); the
   structured exceptions' translator (none called here) */
#if defined(__cplusplus) && !defined(RC_INVOKED)
extern "C++" {
struct _EXCEPTION_POINTERS;
typedef void(__cdecl *_se_translator_function)(unsigned int, struct _EXCEPTION_POINTERS *);
inline _se_translator_function _set_se_translator(_se_translator_function f) { (void)f; return nullptr; }
template <size_t N> inline errno_t strcpy_s(char (&d)[N], const char *s) { return strcpy_s(d, N, s); }
template <size_t N> inline errno_t strcat_s(char (&d)[N], const char *s) { return strcat_s(d, N, s); }
template <size_t N> inline errno_t strncpy_s(char (&d)[N], const char *s, size_t n) { return strncpy_s(d, N, s, n); }
template <size_t N> inline int sprintf_s(char (&d)[N], const char *f, ...) {
    va_list ap;
    va_start(ap, f);
    int r = vsprintf_s(d, N, f, ap);
    va_end(ap);
    return r;
}
#if __SIZEOF_WCHAR_T__ == 2
template <size_t N> inline errno_t wcscpy_s(wchar_t (&d)[N], const wchar_t *s) { return wcscpy_s(d, N, s); }
template <size_t N> inline errno_t wcscat_s(wchar_t (&d)[N], const wchar_t *s) { return wcscat_s(d, N, s); }
template <size_t N> inline errno_t wcsncpy_s(wchar_t (&d)[N], const wchar_t *s, size_t n) { return wcsncpy_s(d, N, s, n); }
template <size_t N> inline errno_t wcsncat_s(wchar_t (&d)[N], const wchar_t *s, size_t n) { return wcsncat_s(d, N, s, n); }
template <size_t N> inline int swprintf_s(wchar_t (&d)[N], const wchar_t *f, ...) {
    va_list ap;
    va_start(ap, f);
    int r = vswprintf_s(d, N, f, ap);
    va_end(ap);
    return r;
}
template <size_t N> inline errno_t _itow_s(int v, wchar_t (&d)[N], int radix) { return _itow_s(v, d, N, radix); }
template <size_t A, size_t B, size_t C, size_t D>
inline errno_t _wsplitpath_s(const wchar_t *p, wchar_t (&drive)[A], wchar_t (&dir)[B], wchar_t (&name)[C], wchar_t (&ext)[D]) {
    return _wsplitpath_s(p, drive, A, dir, B, name, C, ext, D);
}
#endif
}
#endif

