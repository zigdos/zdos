/* <io.h> (Windows' C library): its low-level file calls as POSIX's */
#pragma once
#pragma GCC system_header
#include <unistd.h>
#include <stdio.h>
#include <fcntl.h>
#define _isatty isatty
#define _fileno fileno
#define _access access
#define _close close
#define _read read
#define _write write
#define _lseek lseek
#define _dup dup
#define _dup2 dup2
#define _unlink unlink
#define _O_RDONLY O_RDONLY
#define _O_WRONLY O_WRONLY
#define _O_RDWR O_RDWR
#define _O_CREAT O_CREAT
#define _O_TRUNC O_TRUNC
#define _O_APPEND O_APPEND
#define _O_EXCL O_EXCL
#define _O_BINARY 0
#define _O_TEXT 0
#define O_BINARY 0
#define _setmode(fd, mode) ((void)(fd), (void)(mode), 0)
/* Windows' handles of the standard streams (others: none) */
#ifdef _WIN32
#include <windows.h>
static inline intptr_t _get_osfhandle(int fd) {
    return fd == 0 ? (intptr_t)GetStdHandle(STD_INPUT_HANDLE) : fd == 1 ? (intptr_t)GetStdHandle(STD_OUTPUT_HANDLE)
         : fd == 2 ? (intptr_t)GetStdHandle(STD_ERROR_HANDLE) : (intptr_t)INVALID_HANDLE_VALUE;
}
#endif
