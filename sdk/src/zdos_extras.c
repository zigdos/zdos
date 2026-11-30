/* BSD's and glibc's extras: strings, rand48, wordexp, backtrace */
#include "zdos_internal.h"
#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <execinfo.h>
#include <glob.h>
#include <limits.h>
#include <pwd.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <unistd.h>
#include <wordexp.h>

/* STRINGS */

ZDOS_WEAK size_t strlcpy(char *dest, const char *src, size_t size) {
    size_t n = strlen(src);
    if (size > 0) {
        size_t k = n < size - 1 ? n : size - 1;
        memcpy(dest, src, k);
        dest[k] = '\0';
    }
    return n;
}

ZDOS_WEAK size_t strlcat(char *dest, const char *src, size_t size) {
    size_t d = strnlen(dest, size), n = strlen(src);
    if (d == size) {
        return size + n;
    }
    size_t k = n < size - d - 1 ? n : size - d - 1;
    memcpy(dest + d, src, k);
    dest[d + k] = '\0';
    return d + n;
}

ZDOS_WEAK char *strsep(char **stringp, const char *delim) {
    char *s = *stringp;
    if (s == NULL) {
        return NULL;
    }
    char *end = s + strcspn(s, delim);
    if (*end != '\0') {
        *end = '\0';
        *stringp = end + 1;
    } else {
        *stringp = NULL;
    }
    return s;
}

ZDOS_WEAK char *stpcpy(char *dest, const char *src) {
    size_t n = strlen(src);
    memcpy(dest, src, n + 1);
    return dest + n;
}

ZDOS_WEAK char *stpncpy(char *dest, const char *src, size_t n) {
    size_t k = strnlen(src, n);
    memcpy(dest, src, k);
    memset(dest + k, 0, n - k);
    return dest + k;
}

ZDOS_WEAK void *mempcpy(void *dest, const void *src, size_t n) {
    return (char *)memcpy(dest, src, n) + n;
}

ZDOS_WEAK void *memrchr(const void *s, int c, size_t n) {
    const unsigned char *p = (const unsigned char *)s + n;
    while (n-- > 0) {
        if (*--p == (unsigned char)c) {
            return (void *)p;
        }
    }
    return NULL;
}

ZDOS_WEAK char *strchrnul(const char *s, int c) {
    while (*s != '\0' && *s != (char)c) {
        s++;
    }
    return (char *)s;
}

ZDOS_WEAK void *rawmemchr(const void *s, int c) {
    const unsigned char *p = s;
    while (*p != (unsigned char)c) {
        p++;
    }
    return (void *)p;
}

ZDOS_WEAK void explicit_bzero(void *s, size_t n) {
    memset(s, 0, n);
    __asm__ volatile("" : : "r"(s) : "memory"); /* the stores stay */
}

ZDOS_WEAK void bcopy(const void *src, void *dest, size_t n) {
    memmove(dest, src, n);
}

ZDOS_WEAK char *index(const char *s, int c) {
    return strchr(s, c);
}

ZDOS_WEAK char *rindex(const char *s, int c) {
    return strrchr(s, c);
}

ZDOS_WEAK int ffs(int i) {
    return i != 0 ? __builtin_ctz((unsigned)i) + 1 : 0;
}

ZDOS_WEAK int ffsl(long i) {
    return i != 0 ? __builtin_ctzl((unsigned long)i) + 1 : 0;
}

ZDOS_WEAK int ffsll(long long i) {
    return i != 0 ? __builtin_ctzll((unsigned long long)i) + 1 : 0;
}

ZDOS_WEAK int fls(int i) {
    return i != 0 ? (int)(sizeof(i) * CHAR_BIT) - __builtin_clz((unsigned)i) : 0;
}

ZDOS_WEAK int flsl(long i) {
    return i != 0 ? (int)(sizeof(i) * CHAR_BIT) - __builtin_clzl((unsigned long)i) : 0;
}

ZDOS_WEAK int flsll(long long i) {
    return i != 0 ? (int)(sizeof(i) * CHAR_BIT) - __builtin_clzll((unsigned long long)i) : 0;
}

/* strverscmp: what the common start leaves (outside a number, in a
   number's leading zeros, in the digits after them, in an integer)
   decides how the first differing characters compare */
enum { VS_TEXT, VS_ZEROS, VS_FRACTION, VS_INTEGER };

static int vs_next(int state, int c) {
    if (!isdigit(c)) {
        return VS_TEXT;
    }
    if (state == VS_TEXT) {
        return c == '0' ? VS_ZEROS : VS_INTEGER;
    }
    if (state == VS_ZEROS) {
        return c == '0' ? VS_ZEROS : VS_FRACTION;
    }
    return state;
}

// Two integers from here: the one with more digits, else diff
static int vs_longer(const unsigned char *p, const unsigned char *q, int diff) {
    for (; isdigit(*p); p++, q++) {
        if (!isdigit(*q)) {
            return 1;
        }
    }
    return isdigit(*q) ? -1 : diff;
}

ZDOS_WEAK int strverscmp(const char *s1, const char *s2) {
    const unsigned char *p = (const unsigned char *)s1, *q = (const unsigned char *)s2;
    int state = VS_TEXT;
    for (; *p == *q; p++, q++) {
        if (*p == '\0') {
            return 0;
        }
        state = vs_next(state, *p);
    }
    int diff = *p - *q;
    bool dp = isdigit(*p) != 0, dq = isdigit(*q) != 0;
    switch (state) {
        case VS_TEXT: return dp && dq && *p != '0' && *q != '0' ? vs_longer(p, q, diff) : diff;
        case VS_INTEGER:
            if (dp && dq) {
                return vs_longer(p, q, diff);
            }
            return dp ? 1 : dq ? -1 : diff;
        case VS_ZEROS: /* the number that goes on is the smaller: */
            return dp && !dq ? -1 : dq && !dp ? 1 : diff;
        default: return diff;
    }
}

ZDOS_WEAK int versionsort(const struct dirent **a, const struct dirent **b) {
    return strverscmp((*a)->d_name, (*b)->d_name);
}

/* NUMBERS AND OPTIONS */

ZDOS_WEAK void *reallocarray(void *ptr, size_t count, size_t size) {
    if (size != 0 && count > SIZE_MAX / size) {
        errno = ENOMEM;
        return NULL;
    }
    return realloc(ptr, count * size);
}

ZDOS_WEAK long long strtonum(const char *s, long long minval, long long maxval, const char **errstr) {
    const char *why = NULL;
    int saved = errno, e = 0;
    long long v = 0;
    if (s == NULL || minval > maxval) {
        why = "invalid";
        e = EINVAL;
    } else {
        char *end;
        errno = 0;
        v = strtoll(s, &end, 10);
        if (end == s || *end != '\0') {
            why = "invalid";
            e = EINVAL;
        } else if ((v == LLONG_MIN && errno == ERANGE) || v < minval) {
            why = "too small";
            e = ERANGE;
        } else if ((v == LLONG_MAX && errno == ERANGE) || v > maxval) {
            why = "too large";
            e = ERANGE;
        }
    }
    errno = why != NULL ? e : saved;
    if (errstr != NULL) {
        *errstr = why;
    }
    return why != NULL ? 0 : v;
}

ZDOS_WEAK int getsubopt(char **optionp, char *const *tokens, char **valuep) {
    char *s = *optionp;
    *valuep = NULL;
    if (s == NULL || *s == '\0') {
        return -1;
    }
    char *end = strchr(s, ',');
    if (end != NULL) {
        *end = '\0';
        *optionp = end + 1;
    } else {
        *optionp = s + strlen(s);
    }
    char *eq = strchr(s, '=');
    if (eq != NULL) {
        *eq = '\0';
    }
    for (int i = 0; tokens[i] != NULL; i++) {
        if (strcmp(s, tokens[i]) == 0) {
            *valuep = eq != NULL ? eq + 1 : NULL;
            return i;
        }
    }
    if (eq != NULL) { /* unknown: the whole suboption back */
        *eq = '=';
    }
    *valuep = s;
    return -1;
}

ZDOS_WEAK size_t confstr(int name, char *buf, size_t len) {
    if (name != _CS_PATH) {
        errno = EINVAL;
        return 0;
    }
    char path[] = "C:\\APPS";
    const char *spec = getenv("COMSPEC");
    if (spec != NULL && spec[0] != '\0' && spec[1] == ':') {
        path[0] = spec[0];
    }
    if (len > 0) {
        size_t k = sizeof(path) - 1 < len - 1 ? sizeof(path) - 1 : len - 1;
        memcpy(buf, path, k);
        buf[k] = '\0';
    }
    return sizeof(path);
}

/* RANDOM NUMBERS */

ZDOS_WEAK int rand_r(unsigned int *seed) {
    uint32_t z = *seed += 0x9e3779b9u; /* a Weyl sequence, mixed */
    z = (z ^ (z >> 16)) * 0x85ebca6bu;
    z = (z ^ (z >> 13)) * 0xc2b2ae35u;
    return (int)((z ^ (z >> 16)) >> 1);
}

static unsigned short r48_x[3] = {0x330e, 0xabcd, 0x1234};
static unsigned short r48_a[3] = {0xe66d, 0xdeec, 0x0005};
static unsigned short r48_c = 0x000b;

// x = (a x + c) mod 2^48, in place
static uint64_t r48_step(unsigned short x[3]) {
    uint64_t v = x[0] | (uint64_t)x[1] << 16 | (uint64_t)x[2] << 32;
    uint64_t a = r48_a[0] | (uint64_t)r48_a[1] << 16 | (uint64_t)r48_a[2] << 32;
    v = (a * v + r48_c) & 0xffffffffffffull;
    x[0] = (unsigned short)v;
    x[1] = (unsigned short)(v >> 16);
    x[2] = (unsigned short)(v >> 32);
    return v;
}

static void r48_default(void) {
    r48_a[0] = 0xe66d;
    r48_a[1] = 0xdeec;
    r48_a[2] = 0x0005;
    r48_c = 0x000b;
}

ZDOS_WEAK double erand48(unsigned short xsubi[3]) {
    return (double)r48_step(xsubi) / 281474976710656.0; /* 2^48 */
}

ZDOS_WEAK double drand48(void) {
    return erand48(r48_x);
}

ZDOS_WEAK long nrand48(unsigned short xsubi[3]) {
    return (long)(r48_step(xsubi) >> 17);
}

ZDOS_WEAK long lrand48(void) {
    return nrand48(r48_x);
}

ZDOS_WEAK long jrand48(unsigned short xsubi[3]) {
    return (long)(int32_t)(uint32_t)(r48_step(xsubi) >> 16);
}

ZDOS_WEAK long mrand48(void) {
    return jrand48(r48_x);
}

ZDOS_WEAK void srand48(long seed) {
    r48_x[0] = 0x330e;
    r48_x[1] = (unsigned short)seed;
    r48_x[2] = (unsigned short)((unsigned long)seed >> 16);
    r48_default();
}

ZDOS_WEAK unsigned short *seed48(unsigned short seed16v[3]) {
    static unsigned short old[3];
    memcpy(old, r48_x, sizeof(old));
    memcpy(r48_x, seed16v, sizeof(r48_x));
    r48_default();
    return old;
}

ZDOS_WEAK void lcong48(unsigned short param[7]) {
    memcpy(r48_x, param, 3 * sizeof(*param));
    memcpy(r48_a, param + 3, 3 * sizeof(*param));
    r48_c = param[6];
}

/* execinfo.h */

__attribute__((noinline)) ZDOS_WEAK int backtrace(void **buffer, int size) {
    if (size <= 0) {
        return 0;
    }
    buffer[0] = __builtin_return_address(0);
    return 1;
}

ZDOS_WEAK char **backtrace_symbols(void *const *buffer, int size) {
    enum { TEXT = 2 + 2 * sizeof(void *) + 1 }; /* "0x" and the digits */
    char **list = malloc((size > 0 ? (size_t)size : 1) * (sizeof(char *) + TEXT));
    if (list == NULL) {
        return NULL;
    }
    char *text = (char *)(list + (size > 0 ? size : 0));
    for (int i = 0; i < size; i++) {
        list[i] = text + (size_t)i * TEXT;
        snprintf(list[i], TEXT, "0x%lx", (unsigned long)(uintptr_t)buffer[i]);
    }
    return list;
}

ZDOS_WEAK void backtrace_symbols_fd(void *const *buffer, int size, int fd) {
    for (int i = 0; i < size; i++) {
        char line[2 + 2 * sizeof(void *) + 2];
        int n = snprintf(line, sizeof(line), "0x%lx\n", (unsigned long)(uintptr_t)buffer[i]);
        if (n > 0 && write(fd, line, (size_t)n) < 0) {
            return;
        }
    }
}

/* WORDEXP */

struct we_word {
    char *s;
    size_t len, cap;
    bool started;     /* quotes make a word even when empty */
    bool glob;        /* an unquoted * ? [ */
    bool quoted_glob; /* a quoted one: no wildcards then (\ can't escape) */
};

static bool we_put(struct we_word *w, char c) {
    if (w->len + 1 >= w->cap) {
        size_t cap = w->cap != 0 ? w->cap * 2 : 64;
        char *s = realloc(w->s, cap);
        if (s == NULL) {
            return false;
        }
        w->s = s;
        w->cap = cap;
    }
    w->s[w->len++] = c;
    w->s[w->len] = '\0';
    w->started = true;
    return true;
}

static bool we_vector_add(wordexp_t *we, char *word) {
    size_t at = we->we_offs + we->we_wordc;
    char **v = realloc(we->we_wordv, (at + 2) * sizeof(char *));
    if (v == NULL) {
        return false;
    }
    v[at] = word;
    v[at + 1] = NULL;
    we->we_wordv = v;
    we->we_wordc++;
    return true;
}

// The word (its wildcards' matches) into we: 0 or WRDE_NOSPACE
static int we_end(wordexp_t *we, struct we_word *w) {
    if (!w->started) {
        return 0;
    }
    int r = 0;
    glob_t g;
    int found = w->glob && !w->quoted_glob ? glob(w->s, GLOB_NOCHECK, NULL, &g) : -1;
    if (found > 0) {
        globfree(&g);
    }
    if (found == GLOB_NOSPACE) {
        r = WRDE_NOSPACE;
    } else if (found == 0) {
        for (size_t i = 0; r == 0 && i < g.gl_pathc; i++) {
            char *copy = strdup(g.gl_pathv[i]);
            if (copy == NULL || !we_vector_add(we, copy)) {
                free(copy);
                r = WRDE_NOSPACE;
            }
        }
        globfree(&g);
    } else { /* no wildcards, or a folder that can't be read: */
        char *copy = strdup(w->s != NULL ? w->s : "");
        if (copy == NULL || !we_vector_add(we, copy)) {
            free(copy);
            r = WRDE_NOSPACE;
        }
    }
    w->len = 0;
    if (w->s != NULL) {
        w->s[0] = '\0';
    }
    w->started = w->glob = w->quoted_glob = false;
    return r;
}

static bool we_blank(char c) {
    return c == ' ' || c == '\t';
}

static bool we_globchar(char c) {
    return c == '*' || c == '?' || c == '[';
}

// Text into the word: quoted as it is, else split at blanks
static int we_text(wordexp_t *we, struct we_word *w, const char *t, bool quoted) {
    for (; *t != '\0'; t++) {
        if (!quoted && (we_blank(*t) || *t == '\n')) {
            int r = we_end(we, w);
            if (r != 0) {
                return r;
            }
            continue;
        }
        if (we_globchar(*t)) {
            if (quoted) {
                w->quoted_glob = true;
            } else {
                w->glob = true;
            }
        }
        if (!we_put(w, *t)) {
            return WRDE_NOSPACE;
        }
    }
    if (quoted) {
        w->started = true;
    }
    return 0;
}

// $NAME or ${NAME} at *sp ($ itself already taken): 0, or an error
static int we_dollar(wordexp_t *we, struct we_word *w, const char **sp, bool quoted, int flags) {
    const char *s = *sp;
    if (*s == '(') {
        return WRDE_CMDSUB;
    }
    bool braced = *s == '{';
    const char *name = braced ? s + 1 : s;
    size_t n = 0;
    if (isalpha((unsigned char)name[0]) || name[0] == '_') {
        while (isalnum((unsigned char)name[n]) || name[n] == '_') {
            n++;
        }
    }
    if (braced && (n == 0 || name[n] != '}')) {
        return WRDE_SYNTAX; /* only ${NAME} */
    }
    if (n == 0) { /* a $ alone: */
        *sp = s;
        return we_put(w, '$') ? 0 : WRDE_NOSPACE;
    }
    char var[128];
    if (n >= sizeof(var)) {
        return WRDE_BADVAL;
    }
    memcpy(var, name, n);
    var[n] = '\0';
    *sp = name + n + (braced ? 1 : 0);
    const char *value = getenv(var);
    if (value == NULL) {
        return (flags & WRDE_UNDEF) ? WRDE_BADVAL : 0;
    }
    return we_text(we, w, value, quoted);
}

// ~ or ~user at a word's start: its home, or the text as it is
static int we_tilde(wordexp_t *we, struct we_word *w, const char **sp) {
    const char *s = *sp;
    size_t n = 0;
    while (s[n] != '\0' && s[n] != '/' && s[n] != '\\' && !we_blank(s[n]) && s[n] != '\n') {
        n++;
    }
    char user[64];
    const char *home = NULL;
    if (n == 0) {
        home = getenv("HOME");
    } else if (n < sizeof(user)) {
        memcpy(user, s, n);
        user[n] = '\0';
        struct passwd *pw = getpwnam(user);
        home = pw != NULL ? pw->pw_dir : NULL;
    }
    if (home == NULL) {
        return we_put(w, '~') ? 0 : WRDE_NOSPACE;
    }
    *sp = s + n;
    return we_text(we, w, home, true);
}

ZDOS_WEAK void wordfree(wordexp_t *we) {
    if (we == NULL || we->we_wordv == NULL) {
        return;
    }
    for (size_t i = 0; i < we->we_wordc; i++) {
        free(we->we_wordv[we->we_offs + i]);
    }
    free(we->we_wordv);
    we->we_wordv = NULL;
    we->we_wordc = 0;
}

ZDOS_WEAK int wordexp(const char *words, wordexp_t *we, int flags) {
    if (flags & WRDE_REUSE) {
        wordfree(we);
    }
    if (!(flags & WRDE_APPEND)) {
        we->we_wordc = 0;
        we->we_wordv = NULL;
        if (!(flags & WRDE_DOOFFS)) {
            we->we_offs = 0;
        }
    }
    if (we->we_wordv == NULL) {
        we->we_wordv = calloc(we->we_offs + 1, sizeof(char *));
        if (we->we_wordv == NULL) {
            return WRDE_NOSPACE;
        }
    }
    struct we_word w = {0};
    int r = 0;
    char quote = 0; /* ' or " while inside */
    const char *s = words;
    while (r == 0 && *s != '\0') {
        char c = *s++;
        if (quote == '\'') {
            if (c == '\'') {
                quote = 0;
            } else {
                if (we_globchar(c)) {
                    w.quoted_glob = true;
                }
                r = we_put(&w, c) ? 0 : WRDE_NOSPACE;
            }
            continue;
        }
        if (c == '`') {
            r = WRDE_CMDSUB;
        } else if (c == '$') {
            r = we_dollar(we, &w, &s, quote != 0, flags);
        } else if (quote == '"') {
            if (c == '"') {
                quote = 0;
            } else if (c == '\\' && (*s == '$' || *s == '`' || *s == '"' || *s == '\\' || *s == '\n')) {
                r = we_put(&w, *s++) ? 0 : WRDE_NOSPACE;
            } else {
                if (we_globchar(c)) {
                    w.quoted_glob = true;
                }
                r = we_put(&w, c) ? 0 : WRDE_NOSPACE;
            }
        } else if (c == '\'' || c == '"') {
            quote = c;
            w.started = true;
        } else if (we_blank(c)) {
            r = we_end(we, &w);
        } else if (strchr("\n|&;<>(){}", c) != NULL) {
            r = WRDE_BADCHAR;
        } else if (c == '\\' && *s != '\0' && strchr(" \t\n'\"$`|&;<>(){}*?[]#~", *s) != NULL) {
            /* only before what the shell gives meaning (ZDOS paths
               have \ between folders): */
            if (we_globchar(*s)) {
                w.quoted_glob = true;
            }
            r = we_put(&w, *s++) ? 0 : WRDE_NOSPACE;
        } else if (c == '~' && !w.started) {
            r = we_tilde(we, &w, &s);
        } else {
            if (we_globchar(c)) {
                w.glob = true;
            }
            r = we_put(&w, c) ? 0 : WRDE_NOSPACE;
        }
    }
    if (r == 0 && quote != 0) {
        r = WRDE_SYNTAX;
    }
    if (r == 0) {
        r = we_end(we, &w);
    }
    free(w.s);
    return r;
}
