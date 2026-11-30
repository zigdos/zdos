/* For C++ with 16-bit wchar_t (-fshort-wchar): the functions the
 * compiler calls for libc++'s __builtin_wcslen, __builtin_wmemchr ...
 * (by these names; the C library's take 32-bit characters, weak there).
 * In that libc++.a only. Not wchar.h: its are inline, of the same names. */
#include <stddef.h>

typedef unsigned short zdos_w16;

size_t wcslen(const zdos_w16 *s) {
    const zdos_w16 *p = s;
    while (*p) ++p;
    return (size_t)(p - s);
}

zdos_w16 *wmemcpy(zdos_w16 *d, const zdos_w16 *s, size_t n) {
    return (zdos_w16 *)__builtin_memcpy(d, s, n * 2);
}

zdos_w16 *wmemmove(zdos_w16 *d, const zdos_w16 *s, size_t n) {
    return (zdos_w16 *)__builtin_memmove(d, s, n * 2);
}

zdos_w16 *wmemset(zdos_w16 *d, zdos_w16 c, size_t n) {
    for (size_t i = 0; i < n; ++i) d[i] = c;
    return d;
}

int wmemcmp(const zdos_w16 *a, const zdos_w16 *b, size_t n) {
    for (size_t i = 0; i < n; ++i)
        if (a[i] != b[i]) return a[i] < b[i] ? -1 : 1;
    return 0;
}

zdos_w16 *wmemchr(const zdos_w16 *s, zdos_w16 c, size_t n) {
    for (size_t i = 0; i < n; ++i)
        if (s[i] == c) return (zdos_w16 *)(s + i);
    return 0;
}
