/* main for Win32 programs: their WinMain, or wWinMain, with
 * the command line after the program's name (arguments with
 * spaces quoted again). Each default (weak) one calls the other:
 * a program defines either. The arguments also as Microsoft's
 * runtime has them: __argc, __argv, __wargv. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "windows.h"

int __argc;
char **__argv;
wchar_t **__wargv;

/* GUI, DPI-aware unless the program says otherwise (a weak default) */
__asm__(".weak zdos_program_flags\n.set zdos_program_flags, 5\n");
/* API 2 (ZDOS 0.3, its Win32 libraries and ZWIN) unless it says */
__asm__(".weak zdos_api_version\n.set zdos_api_version, 2\n");

static char line[1024];

__attribute__((weak)) int WINAPI wWinMain(HINSTANCE self, HINSTANCE prev, LPWSTR cmd, int show) {
    (void)self, (void)prev, (void)cmd, (void)show;
    fputs("No WinMain or wWinMain\n", stderr);
    return 1;
}

/* UTF-8 as UTF-16 into out (cap units with the 0): its length */
static size_t widen(const char *s, WCHAR *out, size_t cap) {
    size_t k = 0;
    const unsigned char *p = (const unsigned char *)s;
    while (*p && k + 2 < cap) {
        unsigned c = *p++;
        int more = c >= 0xF0 ? 3 : c >= 0xE0 ? 2 : c >= 0xC0 ? 1 : 0;
        if (more) c &= 0x3F >> more;
        else if (c >= 0x80) c = '?';
        while (more-- > 0 && (*p & 0xC0) == 0x80) c = c << 6 | (*p++ & 0x3F);
        if (c >= 0x10000) {
            c -= 0x10000;
            out[k++] = (WCHAR)(0xD800 + (c >> 10));
            out[k++] = (WCHAR)(0xDC00 + (c & 0x3FF));
        } else {
            out[k++] = (WCHAR)c;
        }
    }
    out[k] = 0;
    return k;
}

__attribute__((weak)) int WINAPI WinMain(HINSTANCE self, HINSTANCE prev, LPSTR cmd, int show) {
    static WCHAR wide[sizeof line];
    widen(cmd, wide, sizeof wide / sizeof wide[0]);
    return wWinMain(self, prev, wide, show);
}

extern int zdos_wchar_bits;

int main(int argc, char **argv) {
    zdos_wchar_bits = 16; /* the C library's %ls: UTF-16, as Windows' */
    size_t n = 0;
    for (int i = 1; i < argc && n + 4 < sizeof line; i++) {
        if (i > 1) line[n++] = ' ';
        size_t k = strlen(argv[i]);
        int quote = k == 0 || strpbrk(argv[i], " \t") != NULL;
        if (k > sizeof line - 4 - n) k = sizeof line - 4 - n;
        if (quote) line[n++] = '"';
        memcpy(line + n, argv[i], k);
        n += k;
        if (quote) line[n++] = '"';
    }
    line[n] = 0;
    __argc = argc;
    __argv = argv;
    __wargv = (wchar_t **)calloc((size_t)argc + 1, sizeof(wchar_t *));
    for (int i = 0; __wargv && i < argc; i++) {
        size_t cap = strlen(argv[i]) + 2;
        WCHAR *w = (WCHAR *)malloc(cap * sizeof(WCHAR));
        if (w) widen(argv[i], w, cap);
        __wargv[i] = (wchar_t *)w;
    }
    return WinMain(GetModuleHandleA(NULL), NULL, line, SW_SHOWDEFAULT);
}
