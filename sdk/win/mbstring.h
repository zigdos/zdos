/* <mbstring.h>: Microsoft's multibyte string functions, for the old
   Asian code pages' two-byte characters. ZDOS's code page is UTF-8,
   which Windows treats as single-byte here (no lead bytes): the byte
   functions. Inline. */
#pragma once
#pragma GCC system_header
#ifndef RC_INVOKED
#include <string.h>
#include <ctype.h>
#include <strings.h>
#endif
#ifdef __cplusplus
extern "C" {
#endif
static inline size_t _mbslen(const unsigned char *s) { return strlen((const char *)s); }
static inline size_t _mbstrlen(const char *s) { return strlen(s); }
static inline size_t _mbsnbcnt(const unsigned char *s, size_t n) { size_t k = strlen((const char *)s); return k < n ? k : n; }
static inline size_t _mbsnccnt(const unsigned char *s, size_t n) { return _mbsnbcnt(s, n); }
static inline unsigned char *_mbscpy(unsigned char *d, const unsigned char *s) { return (unsigned char *)strcpy((char *)d, (const char *)s); }
static inline unsigned char *_mbsncpy(unsigned char *d, const unsigned char *s, size_t n) { return (unsigned char *)strncpy((char *)d, (const char *)s, n); }
static inline unsigned char *_mbsnbcpy(unsigned char *d, const unsigned char *s, size_t n) { return (unsigned char *)strncpy((char *)d, (const char *)s, n); }
static inline unsigned char *_mbscat(unsigned char *d, const unsigned char *s) { return (unsigned char *)strcat((char *)d, (const char *)s); }
static inline unsigned char *_mbsncat(unsigned char *d, const unsigned char *s, size_t n) { return (unsigned char *)strncat((char *)d, (const char *)s, n); }
static inline unsigned char *_mbsnbcat(unsigned char *d, const unsigned char *s, size_t n) { return (unsigned char *)strncat((char *)d, (const char *)s, n); }
static inline int _mbscmp(const unsigned char *a, const unsigned char *b) { return strcmp((const char *)a, (const char *)b); }
static inline int _mbsncmp(const unsigned char *a, const unsigned char *b, size_t n) { return strncmp((const char *)a, (const char *)b, n); }
static inline int _mbsnbcmp(const unsigned char *a, const unsigned char *b, size_t n) { return strncmp((const char *)a, (const char *)b, n); }
static inline int _mbsicmp(const unsigned char *a, const unsigned char *b) { return strcasecmp((const char *)a, (const char *)b); }
static inline int _mbsnicmp(const unsigned char *a, const unsigned char *b, size_t n) { return strncasecmp((const char *)a, (const char *)b, n); }
static inline int _mbsnbicmp(const unsigned char *a, const unsigned char *b, size_t n) { return strncasecmp((const char *)a, (const char *)b, n); }
static inline unsigned char *_mbschr(const unsigned char *s, unsigned int c) { return (unsigned char *)strchr((const char *)s, (int)c); }
static inline unsigned char *_mbsrchr(const unsigned char *s, unsigned int c) { return (unsigned char *)strrchr((const char *)s, (int)c); }
static inline unsigned char *_mbsstr(const unsigned char *s, const unsigned char *t) { return (unsigned char *)strstr((const char *)s, (const char *)t); }
static inline unsigned char *_mbspbrk(const unsigned char *s, const unsigned char *t) { return (unsigned char *)strpbrk((const char *)s, (const char *)t); }
static inline size_t _mbsspn(const unsigned char *s, const unsigned char *t) { return strspn((const char *)s, (const char *)t); }
static inline size_t _mbscspn(const unsigned char *s, const unsigned char *t) { return strcspn((const char *)s, (const char *)t); }
static inline unsigned char *_mbstok(unsigned char *s, const unsigned char *t) { return (unsigned char *)strtok((char *)s, (const char *)t); }
static inline unsigned char *_mbsdup(const unsigned char *s) { return (unsigned char *)strdup((const char *)s); }
static inline unsigned char *_mbsupr(unsigned char *s) { for (unsigned char *p = s; *p; ++p) *p = (unsigned char)toupper(*p); return s; }
static inline unsigned char *_mbslwr(unsigned char *s) { for (unsigned char *p = s; *p; ++p) *p = (unsigned char)tolower(*p); return s; }
static inline unsigned char *_mbsrev(unsigned char *s) { size_t n = strlen((char *)s); for (size_t i = 0; i < n / 2; ++i) { unsigned char t = s[i]; s[i] = s[n - 1 - i]; s[n - 1 - i] = t; } return s; }
static inline unsigned char *_mbsinc(const unsigned char *s) { return (unsigned char *)s + 1; }
static inline unsigned char *_mbsdec(const unsigned char *start, const unsigned char *s) { return s > start ? (unsigned char *)s - 1 : 0; }
static inline unsigned int _mbsnextc(const unsigned char *s) { return *s; }
static inline size_t _mbclen(const unsigned char *s) { (void)s; return 1; }
static inline void _mbccpy(unsigned char *d, const unsigned char *s) { *d = *s; }
static inline int _ismbblead(unsigned int c) { (void)c; return 0; }
static inline int _ismbbtrail(unsigned int c) { (void)c; return 0; }
static inline int _ismbslead(const unsigned char *start, const unsigned char *s) { (void)start; (void)s; return 0; }
static inline int _mbbtype(unsigned char c, int type) { (void)c; (void)type; return 0; } /* _MBC_SINGLE */
#ifdef __cplusplus
}
#endif
