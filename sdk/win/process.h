/* <process.h> (Windows' C library): _beginthreadex as KERNEL's CreateThread */
#pragma once
#pragma GCC system_header
#include <windows.h>
typedef unsigned(WINAPI *_beginthreadex_proc_type)(void *);
static inline uintptr_t _beginthreadex(void *sa, unsigned stack, _beginthreadex_proc_type f, void *arg, unsigned flags, unsigned *tid) {
    return (uintptr_t)CreateThread((LPSECURITY_ATTRIBUTES)sa, stack, (LPTHREAD_START_ROUTINE)(void *)f, arg, flags, (LPDWORD)tid);
}
static inline void _endthreadex(unsigned code) { ExitThread(code); }
