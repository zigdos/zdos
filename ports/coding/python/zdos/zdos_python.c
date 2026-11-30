/* ZDOS's paths for Python, and the version for ZDOS */
#include <errno.h>
#include <limits.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "patchlevel.h"
#include "zdos.h"

/* patchlevel.h's, expanded before ZDOS_FILE_VERSION's # */
#define PY_FILE_VERSION(a, b, c) ZDOS_FILE_VERSION(a, b, c, 0)
#define PY_FILE_VERSION_OF(a, b, c) PY_FILE_VERSION(a, b, c)
PY_FILE_VERSION_OF(PY_MAJOR_VERSION, PY_MINOR_VERSION, PY_MICRO_VERSION);

/* ZDOS's own form, as Windows writes paths: "C:\DOCS" for "C:/DOCS"
   or "/C:/DOCS", in place */
static void native_form(char *buf) {
    size_t n = strlen(buf);
    if (n >= 3 && buf[0] == '/' && buf[2] == ':') {
        memmove(buf, buf + 1, n);
        n--;
    }
    for (size_t i = 0; i < n; i++) {
        if (buf[i] == '/') {
            buf[i] = '\\';
        }
    }
}

/* z into buf of size bytes, or a new one (buf NULL) */
static char *copy_out(const char *z, char *buf, size_t size) {
    size_t n = strlen(z) + 1;
    if (buf == NULL) {
        if (size != 0 && n > size) {
            errno = ERANGE;
            return NULL;
        }
        buf = malloc(n);
        if (buf == NULL) {
            errno = ENOMEM;
            return NULL;
        }
    } else if (n > size) {
        errno = ERANGE;
        return NULL;
    }
    memcpy(buf, z, n);
    return buf;
}

char *_Py_zdos_getcwd(char *buf, size_t size) {
    char z[PATH_MAX + 2];
    if (getcwd(z, PATH_MAX) == NULL) {
        return NULL;
    }
    native_form(z);
    return copy_out(z, buf, size);
}

char *_Py_zdos_realpath(const char *path, char *resolved) {
    char z[PATH_MAX + 2];
    if (realpath(path, z) == NULL) {
        return NULL;
    }
    native_form(z);
    return copy_out(z, resolved, resolved != NULL ? PATH_MAX : 0);
}

/* For argv[0], which ZDOS gives as "C:\APPS\PYTHON.APP" */
char *_Py_zdos_program_path(const char *path) {
    static char z[PATH_MAX + 2];
    size_t n = strlen(path);
    if (n > PATH_MAX) {
        return (char *)path;
    }
    memcpy(z, path, n + 1);
    native_form(z);
    return z;
}
