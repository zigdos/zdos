/* wchar.h's string functions for 16-bit wchar_t (-fshort-wchar): UTF-16
   units, inline (the C library's take 32-bit wide characters). Case:
   ASCII, as the C locale. */
#ifndef _ZDOS_WCHAR16_H_
#define _ZDOS_WCHAR16_H_
#pragma GCC system_header

#include <stdlib.h>

static inline int zdos_wlower(wchar_t c) { return c >= 'A' && c <= 'Z' ? c + 32 : c; }
static inline size_t wcslen(const wchar_t *s) { const wchar_t *p = s; while (*p) ++p; return (size_t)(p - s); }
static inline size_t wcsnlen(const wchar_t *s, size_t max) { size_t n = 0; while (n < max && s[n]) ++n; return n; }
static inline wchar_t *wcscpy(wchar_t *d, const wchar_t *s) { wchar_t *r = d; while ((*d++ = *s++) != 0) {} return r; }
static inline wchar_t *wcsncpy(wchar_t *d, const wchar_t *s, size_t n) {
    size_t i = 0;
    for (; i < n && s[i]; ++i) d[i] = s[i];
    for (; i < n; ++i) d[i] = 0;
    return d;
}
static inline wchar_t *wcscat(wchar_t *d, const wchar_t *s) { wcscpy(d + wcslen(d), s); return d; }
static inline wchar_t *wcsncat(wchar_t *d, const wchar_t *s, size_t n) {
    wchar_t *e = d + wcslen(d);
    size_t i = 0;
    for (; i < n && s[i]; ++i) e[i] = s[i];
    e[i] = 0;
    return d;
}
static inline int wcscmp(const wchar_t *a, const wchar_t *b) {
    while (*a && *a == *b) { ++a; ++b; }
    return (int)(unsigned short)*a - (int)(unsigned short)*b;
}
static inline int wcsncmp(const wchar_t *a, const wchar_t *b, size_t n) {
    for (; n > 0; --n, ++a, ++b) if (*a != *b || !*a) return (int)(unsigned short)*a - (int)(unsigned short)*b;
    return 0;
}
static inline int wcscasecmp(const wchar_t *a, const wchar_t *b) {
    while (*a && zdos_wlower(*a) == zdos_wlower(*b)) { ++a; ++b; }
    return zdos_wlower(*a) - zdos_wlower(*b);
}
static inline int wcsncasecmp(const wchar_t *a, const wchar_t *b, size_t n) {
    for (; n > 0; --n, ++a, ++b) if (zdos_wlower(*a) != zdos_wlower(*b) || !*a) return zdos_wlower(*a) - zdos_wlower(*b);
    return 0;
}
static inline int wcscoll(const wchar_t *a, const wchar_t *b) { return wcscmp(a, b); }
static inline int _wcsicmp(const wchar_t *a, const wchar_t *b) { return wcscasecmp(a, b); }
static inline int _wcsnicmp(const wchar_t *a, const wchar_t *b, size_t n) { return wcsncasecmp(a, b, n); }
#ifdef __cplusplus
/* C++: the const and non-const forms, as its <cwchar> */
static inline const wchar_t *wcschr(const wchar_t *s, wchar_t c) { for (;; ++s) { if (*s == c) return s; if (!*s) return 0; } }
static inline wchar_t *wcschr(wchar_t *s, wchar_t c) { return (wchar_t *)wcschr((const wchar_t *)s, c); }
static inline const wchar_t *wcsrchr(const wchar_t *s, wchar_t c) { const wchar_t *r = 0; for (;; ++s) { if (*s == c) r = s; if (!*s) return r; } }
static inline wchar_t *wcsrchr(wchar_t *s, wchar_t c) { return (wchar_t *)wcsrchr((const wchar_t *)s, c); }
static inline const wchar_t *wcsstr(const wchar_t *h, const wchar_t *n) {
    size_t k = wcslen(n);
    for (; *h; ++h) if (wcsncmp(h, n, k) == 0) return h;
    return k == 0 ? h : 0;
}
static inline wchar_t *wcsstr(wchar_t *h, const wchar_t *n) { return (wchar_t *)wcsstr((const wchar_t *)h, n); }
static inline const wchar_t *wmemchr(const wchar_t *s, wchar_t c, size_t n) { for (size_t i = 0; i < n; ++i) if (s[i] == c) return s + i; return 0; }
static inline wchar_t *wmemchr(wchar_t *s, wchar_t c, size_t n) { return (wchar_t *)wmemchr((const wchar_t *)s, c, n); }
static inline const wchar_t *wcspbrk(const wchar_t *s, const wchar_t *set) { for (; *s; ++s) for (const wchar_t *p = set; *p; ++p) if (*p == *s) return s; return 0; }
static inline wchar_t *wcspbrk(wchar_t *s, const wchar_t *set) { return (wchar_t *)wcspbrk((const wchar_t *)s, set); }
#else
static inline wchar_t *wmemchr(const wchar_t *s, wchar_t c, size_t n) { for (size_t i = 0; i < n; ++i) if (s[i] == c) return (wchar_t *)s + i; return 0; }
static inline wchar_t *wcspbrk(const wchar_t *s, const wchar_t *set) { for (; *s; ++s) for (const wchar_t *p = set; *p; ++p) if (*p == *s) return (wchar_t *)s; return 0; }
static inline wchar_t *wcschr(const wchar_t *s, wchar_t c) { for (;; ++s) { if (*s == c) return (wchar_t *)s; if (!*s) return 0; } }
static inline wchar_t *wcsrchr(const wchar_t *s, wchar_t c) { const wchar_t *r = 0; for (;; ++s) { if (*s == c) r = s; if (!*s) return (wchar_t *)r; } }
static inline wchar_t *wcsstr(const wchar_t *h, const wchar_t *n) {
    size_t k = wcslen(n);
    for (; *h; ++h) if (wcsncmp(h, n, k) == 0) return (wchar_t *)h;
    return k == 0 ? (wchar_t *)h : 0;
}
#endif
static inline size_t wcsspn(const wchar_t *s, const wchar_t *set) {
    size_t n = 0;
    for (; s[n]; ++n) { const wchar_t *p = set; while (*p && *p != s[n]) ++p; if (!*p) break; }
    return n;
}
static inline size_t wcscspn(const wchar_t *s, const wchar_t *set) {
    size_t n = 0;
    for (; s[n]; ++n) { const wchar_t *p = set; while (*p && *p != s[n]) ++p; if (*p) break; }
    return n;
}
static inline wchar_t *wmemcpy(wchar_t *d, const wchar_t *s, size_t n) { return (wchar_t *)__builtin_memcpy(d, s, n * 2); }
static inline wchar_t *wmemmove(wchar_t *d, const wchar_t *s, size_t n) { return (wchar_t *)__builtin_memmove(d, s, n * 2); }
static inline wchar_t *wmemset(wchar_t *d, wchar_t c, size_t n) { for (size_t i = 0; i < n; ++i) d[i] = c; return d; }
static inline int wmemcmp(const wchar_t *a, const wchar_t *b, size_t n) {
    for (size_t i = 0; i < n; ++i) if (a[i] != b[i]) return a[i] < b[i] ? -1 : 1;
    return 0;
}
static inline long wcstol(const wchar_t *s, wchar_t **end, int base) {
    char buf[64];
    size_t i = 0;
    while (s[i] && i < sizeof(buf) - 1 && s[i] < 128) { buf[i] = (char)s[i]; ++i; }
    buf[i] = 0;
    char *e;
    long v = strtol(buf, &e, base);
    if (end) *end = (wchar_t *)s + (e - buf);
    return v;
}
static inline unsigned long wcstoul(const wchar_t *s, wchar_t **end, int base) {
    char buf[64];
    size_t i = 0;
    while (s[i] && i < sizeof(buf) - 1 && s[i] < 128) { buf[i] = (char)s[i]; ++i; }
    buf[i] = 0;
    char *e;
    unsigned long v = strtoul(buf, &e, base);
    if (end) *end = (wchar_t *)s + (e - buf);
    return v;
}


/* CONVERSIONS: UTF-8 (multibyte) and UTF-16 (wide); a character past
   U+FFFF is two units, the second given by the next call (mbrtowc's
   (size_t)-3, as C11's mbrtoc16), kept in the mbstate_t meanwhile */
#include <errno.h>
#include <stdint.h>
#define ZDOS_W16_LOW 0xFFu /* need: a low surrogate to give (pending) */
#define ZDOS_W16_HIGH 0xFEu /* need: a high surrogate written (pending) */

static inline int mbsinit(const mbstate_t *st) { return !st || st->need == 0; }

static inline size_t mbrtowc(wchar_t *out, const char *s, size_t n, mbstate_t *st) {
    static mbstate_t own;
    if (!st) st = &own;
    if (st->need == ZDOS_W16_LOW) {
        if (out) *out = (wchar_t)st->pending;
        st->need = 0;
        st->pending = 0;
        return (size_t)-3;
    }
    if (!s) { st->need = 0; st->pending = 0; return 0; }
    size_t i = 0;
    unsigned cp = st->pending, need = st->need;
    if (need == 0) {
        if (n == 0) return (size_t)-2;
        unsigned char c = (unsigned char)s[0];
        i = 1;
        if (c < 0x80) cp = c;
        else if ((c >> 5) == 6) { cp = c & 0x1F; need = 1; }
        else if ((c >> 4) == 14) { cp = c & 0x0F; need = 2; }
        else if ((c >> 3) == 30) { cp = c & 0x07; need = 3; }
        else { errno = EILSEQ; return (size_t)-1; }
    }
    while (need && i < n) {
        unsigned char c = (unsigned char)s[i++];
        if ((c & 0xC0) != 0x80) { st->need = 0; st->pending = 0; errno = EILSEQ; return (size_t)-1; }
        cp = cp << 6 | (c & 0x3F);
        --need;
    }
    if (need) { st->pending = cp; st->need = (unsigned char)need; return (size_t)-2; }
    st->pending = 0;
    st->need = 0;
    if (cp > 0x10FFFF || (cp >= 0xD800 && cp < 0xE000)) { errno = EILSEQ; return (size_t)-1; }
    if (cp >= 0x10000) {
        cp -= 0x10000;
        if (out) *out = (wchar_t)(0xD800 + (cp >> 10));
        st->pending = 0xDC00 + (cp & 0x3FF);
        st->need = ZDOS_W16_LOW;
        return i;
    }
    if (out) *out = (wchar_t)cp;
    return cp == 0 ? 0 : i;
}

static inline size_t zdos_w16_utf8(char *out, unsigned cp) {
    if (cp < 0x80) { out[0] = (char)cp; return 1; }
    if (cp < 0x800) { out[0] = (char)(0xC0 | cp >> 6); out[1] = (char)(0x80 | (cp & 0x3F)); return 2; }
    if (cp < 0x10000) {
        out[0] = (char)(0xE0 | cp >> 12); out[1] = (char)(0x80 | ((cp >> 6) & 0x3F)); out[2] = (char)(0x80 | (cp & 0x3F));
        return 3;
    }
    out[0] = (char)(0xF0 | cp >> 18); out[1] = (char)(0x80 | ((cp >> 12) & 0x3F));
    out[2] = (char)(0x80 | ((cp >> 6) & 0x3F)); out[3] = (char)(0x80 | (cp & 0x3F));
    return 4;
}

static inline size_t wcrtomb(char *s, wchar_t wc, mbstate_t *st) {
    static mbstate_t own;
    char tmp[4];
    unsigned c = (unsigned short)wc;
    if (!st) st = &own;
    if (!s) { st->need = 0; st->pending = 0; return 1; }
    if (c >= 0xD800 && c < 0xDC00) { st->pending = c; st->need = ZDOS_W16_HIGH; return 0; }
    if (c >= 0xDC00 && c < 0xE000) {
        if (st->need != ZDOS_W16_HIGH) { errno = EILSEQ; return (size_t)-1; }
        c = 0x10000 + ((st->pending - 0xD800) << 10) + (c - 0xDC00);
    } else if (st->need == ZDOS_W16_HIGH) { st->need = 0; errno = EILSEQ; return (size_t)-1; }
    st->need = 0;
    st->pending = 0;
    size_t n = zdos_w16_utf8(tmp, c);
    __builtin_memcpy(s, tmp, n);
    return n;
}

static inline size_t mbrlen(const char *s, size_t n, mbstate_t *st) {
    static mbstate_t own;
    return mbrtowc(0, s, n, st ? st : &own);
}

static inline size_t mbsnrtowcs(wchar_t *dst, const char **src, size_t nms, size_t len, mbstate_t *st) {
    static mbstate_t own;
    if (!st) st = &own;
    const char *p = *src;
    size_t i = 0, count = 0;
    while (!dst || count < len) {
        wchar_t wc;
        size_t r = mbrtowc(&wc, p + i, nms - i, st);
        if (r == (size_t)-3) { if (dst) dst[count] = wc; ++count; continue; }
        if (r == (size_t)-2) { i = nms; break; }
        if (r == (size_t)-1) { if (dst) *src = p + i; return (size_t)-1; }
        if (r == 0) { if (dst) { dst[count] = 0; *src = 0; } return count; }
        if (dst) dst[count] = wc;
        ++count;
        i += r;
    }
    if (dst) *src = p + i;
    return count;
}

static inline size_t mbsrtowcs(wchar_t *dst, const char **src, size_t len, mbstate_t *st) {
    return mbsnrtowcs(dst, src, SIZE_MAX, len, st);
}

static inline size_t wcsnrtombs(char *dst, const wchar_t **src, size_t nwc, size_t len, mbstate_t *st) {
    static mbstate_t own;
    if (!st) st = &own;
    const wchar_t *p = *src;
    size_t i = 0, n = 0;
    for (; i < nwc; ++i) {
        if (p[i] == 0) {
            if (dst) { if (n >= len) break; dst[n] = 0; *src = 0; }
            return n;
        }
        char tmp[4];
        mbstate_t before = *st;
        size_t r = wcrtomb(tmp, p[i], st);
        if (r == (size_t)-1) { if (dst) *src = p + i; return (size_t)-1; }
        if (dst) {
            if (n + r > len) { *st = before; break; }
            __builtin_memcpy(dst + n, tmp, r);
        }
        n += r;
    }
    if (dst) *src = p + i;
    return n;
}

static inline size_t wcsrtombs(char *dst, const wchar_t **src, size_t len, mbstate_t *st) {
    return wcsnrtombs(dst, src, SIZE_MAX, len, st);
}

static inline wint_t btowc(int c) { return c >= 0 && c < 0x80 ? (wint_t)c : WEOF; }
static inline int wctob(wint_t c) { return c < 0x80 ? (int)c : EOF; }

/* NUMBERS: the digits as narrow text to the C library's (a character
   past ASCII ends the number, as in C) */
#define ZDOS_W16_NUMBER(T, name, call) \
    static inline T name(const wchar_t *s, wchar_t **end ZDOS_W16_BASE_PARAM) { \
        char buf[128]; \
        size_t i = 0; \
        while (s[i] && i < sizeof(buf) - 1 && s[i] < 128) { buf[i] = (char)s[i]; ++i; } \
        buf[i] = 0; \
        char *e; \
        T v = call; \
        if (end) *end = (wchar_t *)s + (e - buf); \
        return v; \
    }
#define ZDOS_W16_BASE_PARAM , int base
ZDOS_W16_NUMBER(long long, wcstoll, strtoll(buf, &e, base))
ZDOS_W16_NUMBER(unsigned long long, wcstoull, strtoull(buf, &e, base))
#undef ZDOS_W16_BASE_PARAM
#define ZDOS_W16_BASE_PARAM
ZDOS_W16_NUMBER(double, wcstod, strtod(buf, &e))
ZDOS_W16_NUMBER(float, wcstof, strtof(buf, &e))
ZDOS_W16_NUMBER(long double, wcstold, strtold(buf, &e))
#undef ZDOS_W16_BASE_PARAM
#undef ZDOS_W16_NUMBER

static inline wchar_t *wcstok(wchar_t *s, const wchar_t *delim, wchar_t **save) {
    if (!s) s = *save;
    s += wcsspn(s, delim);
    if (!*s) { *save = s; return 0; }
    wchar_t *e = s + wcscspn(s, delim);
    if (*e) *e++ = 0;
    *save = e;
    return s;
}

static inline size_t wcsxfrm(wchar_t *d, const wchar_t *s, size_t n) {
    size_t len = wcslen(s);
    if (n > len) wcscpy(d, s);
    return len;
}
#ifndef _LOCALE_T_DEFINED
#define _LOCALE_T_DEFINED
typedef struct zdos_locale *locale_t;
#endif
static inline int wcscoll_l(const wchar_t *a, const wchar_t *b, locale_t l) { (void)l; return wcscmp(a, b); }
static inline size_t wcsxfrm_l(wchar_t *d, const wchar_t *s, size_t n, locale_t l) { (void)l; return wcsxfrm(d, s, n); }

/* FORMATTED TEXT: the format made UTF-8, the C library's printf, the
   result UTF-16 again. %s and %c take narrow arguments, as in C; %ls
   and %lc 16-bit wide ones (a Win32 program's: the C library told by
   its start). Up to 4 KB. */
static inline size_t zdos_w16_narrow(char *out, size_t max, const wchar_t *s) {
    mbstate_t st = {0};
    const wchar_t *p = s;
    size_t n = wcsrtombs(out, &p, max - 1, &st);
    if (n == (size_t)-1) n = 0;
    out[n] = 0;
    return n;
}

static inline int vswprintf(wchar_t *out, size_t n, const wchar_t *format, va_list ap) {
    char f[1024], text[4096];
    zdos_w16_narrow(f, sizeof f, format);
    int len = vsnprintf(text, sizeof text, f, ap);
    if (len < 0) return -1;
    mbstate_t st = {0};
    const char *p = text;
    size_t w = mbsrtowcs(out, &p, n, &st);
    if (w == (size_t)-1 || p != 0) { if (n) out[n - 1] = 0; return -1; } /* didn't fit */
    return (int)w;
}

static inline int swprintf(wchar_t *out, size_t n, const wchar_t *format, ...) {
    va_list ap;
    va_start(ap, format);
    int r = vswprintf(out, n, format, ap);
    va_end(ap);
    return r;
}

static inline int vfwprintf(FILE *f, const wchar_t *format, va_list ap) {
    char fm[1024];
    zdos_w16_narrow(fm, sizeof fm, format);
    return vfprintf(f, fm, ap);
}

static inline int fwprintf(FILE *f, const wchar_t *format, ...) {
    va_list ap;
    va_start(ap, format);
    int r = vfwprintf(f, format, ap);
    va_end(ap);
    return r;
}

static inline int vwprintf(const wchar_t *format, va_list ap) { return vfwprintf(stdout, format, ap); }

static inline int wprintf(const wchar_t *format, ...) {
    va_list ap;
    va_start(ap, format);
    int r = vfwprintf(stdout, format, ap);
    va_end(ap);
    return r;
}

/* scanning: text and format made UTF-8, the C library's sscanf (%s,
   %c and %[ fill narrow buffers, as for printf above) */
static inline int vswscanf(const wchar_t *s, const wchar_t *format, va_list ap) {
    char f[512], text[4096];
    zdos_w16_narrow(f, sizeof f, format);
    zdos_w16_narrow(text, sizeof text, s);
    return vsscanf(text, f, ap);
}

static inline int swscanf(const wchar_t *s, const wchar_t *format, ...) {
    va_list ap;
    va_start(ap, format);
    int r = vswscanf(s, format, ap);
    va_end(ap);
    return r;
}

static inline size_t wcsftime(wchar_t *out, size_t n, const wchar_t *format, const struct tm *tm) {
    char f[512], text[1024];
    zdos_w16_narrow(f, sizeof f, format);
    size_t len = strftime(text, sizeof text, f, tm);
    if (len == 0) return 0;
    mbstate_t st = {0};
    const char *p = text;
    size_t w = mbsrtowcs(out, &p, n, &st);
    return w == (size_t)-1 || p != 0 ? 0 : w;
}

/* STREAMS: the C library's (code points, UTF-8 in the file); a
   character past U+FFFF as two units, each way */
wint_t zdos_w32_fgetwc(FILE *f) __asm__("fgetwc");
wint_t zdos_w32_fputwc(unsigned c, FILE *f) __asm__("fputwc");
wint_t zdos_w32_ungetwc(wint_t c, FILE *f) __asm__("ungetwc");
int zdos_w32_fwide(FILE *f, int mode) __asm__("fwide");
static wint_t zdos_w16_low_in; /* the second unit of the last read */
static wint_t zdos_w16_high_out; /* the first unit of one being written */

static inline wint_t fgetwc(FILE *f) {
    if (zdos_w16_low_in) { wint_t c = zdos_w16_low_in; zdos_w16_low_in = 0; return c; }
    wint_t c = zdos_w32_fgetwc(f);
    if (c != WEOF && c >= 0x10000) {
        c -= 0x10000;
        zdos_w16_low_in = 0xDC00 + (c & 0x3FF);
        return 0xD800 + (c >> 10);
    }
    return c;
}
static inline wint_t getwc(FILE *f) { return fgetwc(f); }
static inline wint_t getwchar(void) { return fgetwc(stdin); }
static inline wint_t fputwc(wchar_t c, FILE *f) {
    unsigned u = (unsigned short)c;
    if (u >= 0xD800 && u < 0xDC00) { zdos_w16_high_out = u; return u; }
    if (u >= 0xDC00 && u < 0xE000 && zdos_w16_high_out) {
        unsigned cp = 0x10000 + ((zdos_w16_high_out - 0xD800) << 10) + (u - 0xDC00);
        zdos_w16_high_out = 0;
        return zdos_w32_fputwc(cp, f) == WEOF ? WEOF : u;
    }
    zdos_w16_high_out = 0;
    return zdos_w32_fputwc(u, f);
}
static inline wint_t putwc(wchar_t c, FILE *f) { return fputwc(c, f); }
static inline wint_t putwchar(wchar_t c) { return fputwc(c, stdout); }
static inline wint_t ungetwc(wint_t c, FILE *f) { return zdos_w32_ungetwc(c, f); }
static inline int fwide(FILE *f, int mode) { return zdos_w32_fwide(f, mode); }
static inline wchar_t *fgetws(wchar_t *s, int n, FILE *f) {
    int i = 0;
    while (i < n - 1) {
        wint_t c = fgetwc(f);
        if (c == WEOF) break;
        s[i++] = (wchar_t)c;
        if (c == '\n') break;
    }
    if (i == 0) return 0;
    s[i] = 0;
    return s;
}
static inline int fputws(const wchar_t *s, FILE *f) {
    for (; *s; ++s) if (fputwc(*s, f) == WEOF) return -1;
    return 0;
}

/* stdlib.h's: UTF-16 units too (mbtowc: a character up to U+FFFF) */
static inline int mbtowc(wchar_t *out, const char *s, size_t n) {
    mbstate_t st = {0};
    if (!s) return 0;
    size_t r = mbrtowc(out, s, n, &st);
    if (r == (size_t)-2 || r == (size_t)-1 || st.need) { errno = EILSEQ; return -1; }
    return (int)r;
}
static inline int wctomb(char *out, wchar_t c) {
    static mbstate_t st;
    if (!out) { st.need = 0; st.pending = 0; return 0; }
    size_t r = wcrtomb(out, c, &st);
    return r == (size_t)-1 ? -1 : (int)r;
}
static inline size_t mbstowcs(wchar_t *out, const char *s, size_t n) {
    mbstate_t st = {0};
    return mbsrtowcs(out, &s, n, &st);
}
static inline size_t wcstombs(char *out, const wchar_t *s, size_t n) {
    mbstate_t st = {0};
    return wcsrtombs(out, &s, n, &st);
}

#endif
