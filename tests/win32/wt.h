/* WT.H: the Win32 suites' cases. A suite is a list of cases, each
   returning NULL or why it failed (why() formats one, CHECK() returns
   it); wt_main runs them all and says, on standard output (the serial
   console) and in RESULTS.TXT beside the program (the window suites
   under ZWIN have no console):
     <TAG> ok <case>            <TAG> FAIL <case>: <why>
     <TAG> PASS <n>             <TAG> FAIL <k> of <n>
   A case that crashes ends the suite: its last "ok" line says where */
#ifndef WT_H
#define WT_H
#include <windows.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>

typedef const char *(*wt_fn)(void);
struct wt_case {
    const char *name;
    wt_fn run;
};
#define CASE(f) {#f, f}
#define COUNT(a) ((int)(sizeof(a) / sizeof((a)[0])))

static char wt_text[512];

/* Why, printf's way, the last error after it */
static const char *why(const char *fmt, ...) {
    DWORD err = GetLastError();
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(wt_text, sizeof wt_text, fmt, ap);
    va_end(ap);
    if (n >= 0 && n < (int)sizeof wt_text - 24)
        snprintf(wt_text + n, sizeof wt_text - n, " (error %lu)", (unsigned long)err);
    return wt_text;
}

#define CHECK(cond, ...)                \
    do {                                \
        if (!(cond))                    \
            return why(__VA_ARGS__);    \
    } while (0)

/* name beside the program (its own folder on the test disk) */
static void beside(char *out, const char *name) {
    GetModuleFileNameA(NULL, out, MAX_PATH);
    strcpy(strrchr(out, '\\') + 1, name);
}

static void wt_line(const char *s) {
    printf("%s\n", s);
    fflush(stdout);
    char path[MAX_PATH];
    beside(path, "RESULTS.TXT");
    FILE *f = fopen(path, "ab");
    if (f) {
        fprintf(f, "%s\r\n", s);
        fclose(f);
    }
}

static int wt_main(const char *tag, const struct wt_case *cases, int n) {
    char line[700];
    int bad = 0;
    for (int i = 0; i < n; i++) {
        SetLastError(0);
        const char *r = cases[i].run();
        if (r) {
            bad++;
            snprintf(line, sizeof line, "%s FAIL %s: %s", tag, cases[i].name, r);
        } else {
            snprintf(line, sizeof line, "%s ok %s", tag, cases[i].name);
        }
        wt_line(line);
    }
    if (bad)
        snprintf(line, sizeof line, "%s FAIL %d of %d", tag, bad, n);
    else
        snprintf(line, sizeof line, "%s PASS %d", tag, n);
    wt_line(line);
    return bad != 0;
}

#endif
