/* ST.H: the SDK suites' cases, as wt.h's for the Win32 ones: each
   returns NULL or why it failed (CHECK); st_main says, on standard
   output (the serial console) and in RESULTS.TXT on the program's
   drive (editions with no serial console):
     <TAG> ok <case>            <TAG> FAIL <case>: <why>
     <TAG> PASS <n>             <TAG> FAIL <k> of <n> */
#ifndef ST_H
#define ST_H
#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>

typedef const char *(*st_fn)(void);
struct st_case {
    const char *name;
    st_fn run;
};
#define CASE(f) {#f, f}
#define COUNT(a) ((int)(sizeof(a) / sizeof((a)[0])))

static char st_text[512];
static char st_drive = 'D'; /* the program's (st_main's argv[0]) */

/* Why, printf's way, errno after it */
static const char *why(const char *fmt, ...) {
    int e = errno;
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(st_text, sizeof st_text, fmt, ap);
    va_end(ap);
    if (n >= 0 && n < (int)sizeof st_text - 32)
        snprintf(st_text + n, sizeof st_text - n, " (%s)", strerror(e));
    return st_text;
}

#define CHECK(cond, ...)             \
    do {                             \
        if (!(cond))                 \
            return why(__VA_ARGS__); \
    } while (0)

static void st_line(const char *s) {
    printf("%s\n", s);
    fflush(stdout);
    char path[16];
    snprintf(path, sizeof path, "%c:/RESULTS.TXT", st_drive);
    FILE *f = fopen(path, "ab");
    if (f) {
        fprintf(f, "%s\r\n", s);
        fclose(f);
    }
}

static int st_main(const char *argv0, const char *tag, const struct st_case *cases, int n) {
    char line[700];
    int bad = 0;
    if (argv0[0] && argv0[1] == ':')
        st_drive = argv0[0];
    for (int i = 0; i < n; i++) {
        errno = 0;
        const char *r = cases[i].run();
        if (r) {
            bad++;
            snprintf(line, sizeof line, "%s FAIL %s: %s", tag, cases[i].name, r);
        } else {
            snprintf(line, sizeof line, "%s ok %s", tag, cases[i].name);
        }
        st_line(line);
    }
    if (bad)
        snprintf(line, sizeof line, "%s FAIL %d of %d", tag, bad, n);
    else
        snprintf(line, sizeof line, "%s PASS %d", tag, n);
    st_line(line);
    return bad != 0;
}
#endif
