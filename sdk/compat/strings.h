#pragma once
#pragma GCC system_header
#ifndef _ZDOS_STRINGS_H_
#define _ZDOS_STRINGS_H_

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

int strcasecmp(const char *s1, const char *s2);   /* ASCII letters */
int strncasecmp(const char *s1, const char *s2, size_t n);
void bzero(void *s, size_t n);
int bcmp(const void *a, const void *b, size_t n);
/* Not for Win32 programs: Windows code takes these names for its own */
#ifndef _WIN32
void bcopy(const void *src, void *dest, size_t n);
char *index(const char *s, int c);
char *rindex(const char *s, int c);
int ffs(int i);
int ffsl(long i);
int ffsll(long long i);
int fls(int i);
int flsl(long i);
int flsll(long long i);
#endif

#ifdef __cplusplus
}
#endif

#endif
