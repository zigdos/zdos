#pragma once
#pragma GCC system_header
#ifndef _ZDOS_EXECINFO_H_
#define _ZDOS_EXECINFO_H_

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Programs keep no frame pointers: backtrace gives the caller's address
   alone. The symbols are addresses ("0x..."), one malloc'd block. */
int backtrace(void **buffer, int size);
char **backtrace_symbols(void *const *buffer, int size);
void backtrace_symbols_fd(void *const *buffer, int size, int fd);

#ifdef __cplusplus
}
#endif
#endif
