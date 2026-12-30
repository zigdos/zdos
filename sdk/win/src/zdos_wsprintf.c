/* Windows' formatting in the C library: wsprintf (user32's on
 * Windows; at most 1024 units out), wnsprintf (shlwapi's) and
 * Microsoft's C runtime's (_snwprintf, _vsnprintf, _scwprintf ...:
 * zdos_mscrt.h). Programs built from source take them from here:
 * the ZDLs have no C. %d %i %u %x %X %o %c %s %S %p %%, flags - 0 #
 * + space, width, precision, sizes l h I64 I32 I z t j w, and floats
 * (Windows' wsprintf has none). W: 16-bit units (WCHAR), A: bytes
 * (UTF-8). */
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>

#define ZDOS_WSPRINTF_MAX 1024

typedef struct {
    void *buf;
    int wide;
    size_t n;
    size_t cap;
    size_t need; /* units the whole result takes */
    int cut; /* some didn't fit */
} zdos_wsp_out;

/* One character (a code point): UTF-16 units or UTF-8 bytes */
static void zdos_wsp_put(zdos_wsp_out *o, uint32_t c)
{
    size_t units = o->wide ? (c >= 0x10000 ? 2 : 1) : (c < 0x80 ? 1 : c < 0x800 ? 2 : c < 0x10000 ? 3 : 4);
    o->need += units;
    if (o->n + units >= o->cap) {
        o->cut = 1;
        o->cap = o->n + 1; /* nothing after a cut */
        return;
    }
    if (!o->wide) {
        char *b = o->buf;
        if (c < 0x80) b[o->n++] = (char)c;
        else if (c < 0x800) { b[o->n++] = (char)(0xC0 | c >> 6); b[o->n++] = (char)(0x80 | (c & 0x3F)); }
        else if (c < 0x10000) { b[o->n++] = (char)(0xE0 | c >> 12); b[o->n++] = (char)(0x80 | ((c >> 6) & 0x3F)); b[o->n++] = (char)(0x80 | (c & 0x3F)); }
        else { b[o->n++] = (char)(0xF0 | c >> 18); b[o->n++] = (char)(0x80 | ((c >> 12) & 0x3F)); b[o->n++] = (char)(0x80 | ((c >> 6) & 0x3F)); b[o->n++] = (char)(0x80 | (c & 0x3F)); }
        return;
    }
    if (o->wide) {
        uint16_t *b = o->buf;
        if (c >= 0x10000) {
            if (o->n + 2 >= o->cap)
                return;
            c -= 0x10000;
            b[o->n++] = (uint16_t)(0xD800 + (c >> 10));
            b[o->n++] = (uint16_t)(0xDC00 + (c & 0x3FF));
            return;
        }
        b[o->n++] = (uint16_t)c;
    }
}

/* Bytes of a narrow function as they are: any code page, or data */
static void zdos_wsp_byte(zdos_wsp_out *o, char c)
{
    o->need++;
    if (o->n + 1 >= o->cap) {
        o->cut = 1;
        o->cap = o->n + 1;
        return;
    }
    ((char *)o->buf)[o->n++] = c;
}

/* A 16-bit string's characters (pairs joined), a UTF-8 one's decoded */
static void zdos_wsp_put16(zdos_wsp_out *o, const uint16_t *s, size_t len)
{
    for (size_t k = 0; k < len; k++) {
        uint32_t c = s[k];
        if (c >= 0xD800 && c < 0xDC00 && k + 1 < len && s[k + 1] >= 0xDC00 && s[k + 1] < 0xE000)
            c = 0x10000 + ((c - 0xD800) << 10) + (s[++k] - 0xDC00);
        zdos_wsp_put(o, c);
    }
}

static void zdos_wsp_put8(zdos_wsp_out *o, const char *s, size_t len)
{
    if (!o->wide) {
        for (size_t k = 0; k < len; k++) zdos_wsp_byte(o, s[k]);
        return;
    }
    for (size_t k = 0; k < len;) {
        unsigned char b = (unsigned char)s[k++];
        uint32_t c = b;
        int more = b >= 0xF0 ? 3 : b >= 0xE0 ? 2 : b >= 0xC0 ? 1 : 0;
        if (more) c = b & (0x3F >> more);
        while (more-- && k < len && ((unsigned char)s[k] & 0xC0) == 0x80) c = c << 6 | ((unsigned char)s[k++] & 0x3F);
        zdos_wsp_put(o, c);
    }
}

static size_t zdos_wsp_len16(const uint16_t *s)
{
    size_t n = 0;
    while (s[n])
        n++;
    return n;
}

static size_t zdos_wsp_len8(const char *s)
{
    size_t n = 0;
    while (s[n])
        n++;
    return n;
}

/* fmt's unit i (16-bit or a byte) */
static uint32_t zdos_wsp_at(const void *fmt, int wide, size_t i)
{
    return wide ? ((const uint16_t *)fmt)[i] : (unsigned char)((const char *)fmt)[i];
}

static int zdos_wsp_format(void *out, int wide, const void *fmt, va_list ap, size_t cap, int *cut, size_t *need)
{
    zdos_wsp_out o = {out, wide, 0, cap, 0, 0};
    size_t i = 0;
    uint32_t c;
    while ((c = zdos_wsp_at(fmt, wide, i)) != 0) {
        i++;
        if (c != '%') {
            if (wide) zdos_wsp_put(&o, c);
            else zdos_wsp_byte(&o, (char)c);
            continue;
        }
        int left = 0, zero = 0, alt = 0, plus = 0, space = 0;
        for (;; i++) {
            uint32_t f = zdos_wsp_at(fmt, wide, i);
            if (f == '-') left = 1;
            else if (f == '0') zero = 1;
            else if (f == '#') alt = 1;
            else if (f == '+') plus = 1;
            else if (f == ' ') space = 1;
            else break;
        }
        size_t width = 0;
        if (zdos_wsp_at(fmt, wide, i) == '*') {
            int w = va_arg(ap, int);
            if (w < 0) { left = 1; w = -w; }
            width = (size_t)w;
            i++;
        }
        while ((c = zdos_wsp_at(fmt, wide, i)) >= '0' && c <= '9') {
            width = width * 10 + (c - '0');
            i++;
        }
        int has_prec = 0;
        size_t prec = 0;
        if (zdos_wsp_at(fmt, wide, i) == '.') {
            has_prec = 1;
            i++;
            if (zdos_wsp_at(fmt, wide, i) == '*') {
                int p = va_arg(ap, int);
                if (p < 0) has_prec = 0; else prec = (size_t)p;
                i++;
            }
            while ((c = zdos_wsp_at(fmt, wide, i)) >= '0' && c <= '9') {
                prec = prec * 10 + (c - '0');
                i++;
            }
        }
        /* sizes: l (long: 64-bit on 64-bit ZDOS), ll, h, I64, I32, I
           (a pointer's), z t j (size_t ...), L (long double), w (wide) */
        int lng = 0, sht = 0, big = 0, ldbl = 0;
        for (;; i++) {
            uint32_t f = zdos_wsp_at(fmt, wide, i);
            if (f == 'l') { if (lng || sizeof(long) == 8) big = 1; lng = 1; }
            else if (f == 'w') lng = 1;
            else if (f == 'h') sht = 1;
            else if (f == 'L') ldbl = 1;
            else if (f == 'z' || f == 't' || f == 'j') big = sizeof(size_t) == 8 || f == 'j';
            else if (f == 'I' && zdos_wsp_at(fmt, wide, i + 1) == '6' && zdos_wsp_at(fmt, wide, i + 2) == '4') { big = 1; i += 2; }
            else if (f == 'I' && zdos_wsp_at(fmt, wide, i + 1) == '3' && zdos_wsp_at(fmt, wide, i + 2) == '2') i += 2;
            else if (f == 'I') big = sizeof(void *) == 8;
            else break;
        }
        uint32_t kind = zdos_wsp_at(fmt, wide, i);
        if (kind == 0)
            break;
        i++;
        char num[72];
        size_t numlen = 0;
        int neg = 0;
        const uint16_t *s16 = NULL;
        const char *s8 = NULL;
        size_t len = 0;
        switch (kind) {
        case '%':
            zdos_wsp_put(&o, '%');
            continue;
        case 'c':
        case 'C': {
            uint32_t v = (uint32_t)va_arg(ap, int) & 0xFFFF;
            size_t k = 1;
            for (; !left && k < width; k++) zdos_wsp_put(&o, ' ');
            if (wide || lng || kind == 'C') zdos_wsp_put(&o, v);
            else zdos_wsp_byte(&o, (char)v);
            for (; left && k < width; k++) zdos_wsp_put(&o, ' ');
            continue;
        }
        case 's':
        case 'S': {
            /* s: the function's own width, S the other; l, h say outright */
            int w = lng ? 1 : sht ? 0 : ((kind == 's') == (wide != 0));
            const void *p = va_arg(ap, const void *);
            if (!p) { s8 = "(null)"; len = 6; }
            else if (w) { s16 = p; len = zdos_wsp_len16(s16); }
            else { s8 = p; len = zdos_wsp_len8(s8); }
            if (has_prec && prec < len)
                len = prec;
            break;
        }
        case 'n':
            (void)va_arg(ap, void *); /* not written (as Windows' default) */
            continue;
        case 'e': case 'E': case 'f': case 'F': case 'g': case 'G': case 'a': case 'A': {
            /* the C library's, its spec rebuilt narrow */
            char spec[32], text[512];
            size_t k = 0;
            spec[k++] = '%';
            if (left) spec[k++] = '-';
            if (plus) spec[k++] = '+';
            if (space) spec[k++] = ' ';
            if (alt) spec[k++] = '#';
            if (zero) spec[k++] = '0';
            spec[k++] = '*';
            spec[k++] = '.';
            spec[k++] = '*';
            if (ldbl) spec[k++] = 'L';
            spec[k++] = (char)kind;
            spec[k] = 0;
            int w = width > 400 ? 400 : (int)width;
            int p = !has_prec ? 6 : prec > 300 ? 300 : (int)prec;
            int n = ldbl ? snprintf(text, sizeof text, spec, w, p, va_arg(ap, long double))
                         : snprintf(text, sizeof text, spec, w, p, va_arg(ap, double));
            if (n > (int)sizeof text - 1) n = (int)sizeof text - 1;
            for (int t = 0; t < n; t++) zdos_wsp_put(&o, (unsigned char)text[t]);
            continue;
        }
        case 'd': case 'i': case 'u': case 'x': case 'X': case 'p': case 'o': {
            uint64_t v;
            if (kind == 'p') v = (uintptr_t)va_arg(ap, void *);
            else if (big) v = va_arg(ap, uint64_t);
            else v = (unsigned)va_arg(ap, unsigned);
            if ((kind == 'd' || kind == 'i')) {
                int64_t sv = big ? (int64_t)v : (int64_t)(int32_t)(uint32_t)v;
                if (sht) sv = (int16_t)sv;
                if (sv < 0) { neg = 1; v = (uint64_t)(-sv); } else v = (uint64_t)sv;
            } else if (sht) v &= 0xFFFF;
            const char *digits = kind == 'X' || kind == 'p' ? "0123456789ABCDEF" : "0123456789abcdef";
            unsigned base = kind == 'x' || kind == 'X' || kind == 'p' ? 16 : kind == 'o' ? 8 : 10;
            char rev[72];
            size_t r = 0;
            if (!(has_prec && prec == 0 && v == 0))
                do { rev[r++] = digits[v % base]; v /= base; } while (v);
            /* a precision: at least that many digits */
            while (has_prec && r < prec && r < sizeof rev) rev[r++] = '0';
            if (alt && base == 8 && (r == 0 || rev[r - 1] != '0')) rev[r++] = '0';
            if (kind == 'p')
                while (r < sizeof(void *) * 2) rev[r++] = '0';
            if (alt && base == 16 && kind != 'p' && !(r == 1 && rev[0] == '0')) { num[numlen++] = '0'; num[numlen++] = kind == 'X' ? 'X' : 'x'; }
            while (r) num[numlen++] = rev[--r];
            /* the sign's place: '-', '+' or ' ' */
            if (!neg && (kind == 'd' || kind == 'i') && (plus || space)) { neg = plus ? 2 : 3; }
            len = numlen + (size_t)(neg != 0);
            if (has_prec) zero = 0;
            break;
        }
        default:
            zdos_wsp_put(&o, '%');
            zdos_wsp_put(&o, kind);
            continue;
        }
        size_t pad = width > len ? width - len : 0;
        int zeros = zero && !left && !s16 && !s8;
        if (!left && !zeros) while (pad--) zdos_wsp_put(&o, ' ');
        if (neg) zdos_wsp_put(&o, neg == 2 ? '+' : neg == 3 ? ' ' : '-');
        if (zeros) while (pad--) zdos_wsp_put(&o, '0');
        if (s16) zdos_wsp_put16(&o, s16, len);
        else if (s8) zdos_wsp_put8(&o, s8, len);
        else for (size_t k = 0; k < numlen; k++) zdos_wsp_put(&o, (unsigned char)num[k]);
        if (left) while (pad--) zdos_wsp_put(&o, ' ');
    }
    if (cap > 0) {
        if (wide) ((uint16_t *)out)[o.n] = 0;
        else ((char *)out)[o.n] = 0;
    }
    if (cut) *cut = o.cut;
    if (need) *need = o.need;
    return (int)o.n;
}

/* Microsoft's C runtime's: Windows' %s (the function's own width),
 * no limit but count.
 * count units at most, the terminator included here;
 * -1 if the result didn't fit (Microsoft: also when only its
 * terminator doesn't fit). _scwprintf ...: the units it takes. */
static int zdos_ms_format(void *out, int wide, size_t count, const void *fmt, va_list ap)
{
    int cut = 0;
    int n = zdos_wsp_format(out, wide, fmt, ap, count, &cut, 0);
    return cut || count == 0 ? -1 : n;
}

int _vsnwprintf(uint16_t *out, size_t count, const uint16_t *fmt, va_list ap)
{
    return zdos_ms_format(out, 1, count, fmt, ap);
}

int _vsnprintf(char *out, size_t count, const char *fmt, va_list ap)
{
    return zdos_ms_format(out, 0, count, fmt, ap);
}

int _snwprintf(uint16_t *out, size_t count, const uint16_t *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    int n = zdos_ms_format(out, 1, count, fmt, ap);
    va_end(ap);
    return n;
}

int _snprintf(char *out, size_t count, const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    int n = zdos_ms_format(out, 0, count, fmt, ap);
    va_end(ap);
    return n;
}

int _vscwprintf(const uint16_t *fmt, va_list ap)
{
    uint16_t none;
    size_t need = 0;
    zdos_wsp_format(&none, 1, fmt, ap, 1, 0, &need);
    return (int)need;
}

int _vscprintf(const char *fmt, va_list ap)
{
    char none;
    size_t need = 0;
    zdos_wsp_format(&none, 0, fmt, ap, 1, 0, &need);
    return (int)need;
}

int _scwprintf(const uint16_t *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    int n = _vscwprintf(fmt, ap);
    va_end(ap);
    return n;
}

/* wsprintf and wnsprintf: size units at most, the terminator
   included; wnsprintf -1 for a size under 1 */
int wvsprintfW(uint16_t *out, const uint16_t *fmt, va_list ap)
{
    return zdos_wsp_format(out, 1, fmt, ap, ZDOS_WSPRINTF_MAX, 0, 0);
}

int wvsprintfA(char *out, const char *fmt, va_list ap)
{
    return zdos_wsp_format(out, 0, fmt, ap, ZDOS_WSPRINTF_MAX, 0, 0);
}

int wsprintfW(uint16_t *out, const uint16_t *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    int n = wvsprintfW(out, fmt, ap);
    va_end(ap);
    return n;
}

int wsprintfA(char *out, const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    int n = wvsprintfA(out, fmt, ap);
    va_end(ap);
    return n;
}

int wvnsprintfW(uint16_t *out, int size, const uint16_t *fmt, va_list ap)
{
    if (size <= 0)
        return -1;
    return zdos_wsp_format(out, 1, fmt, ap, (size_t)size, 0, 0);
}

int wvnsprintfA(char *out, int size, const char *fmt, va_list ap)
{
    if (size <= 0)
        return -1;
    return zdos_wsp_format(out, 0, fmt, ap, (size_t)size, 0, 0);
}

int wnsprintfW(uint16_t *out, int size, const uint16_t *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    int n = wvnsprintfW(out, size, fmt, ap);
    va_end(ap);
    return n;
}

int wnsprintfA(char *out, int size, const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    int n = wvnsprintfA(out, size, fmt, ap);
    va_end(ap);
    return n;
}
