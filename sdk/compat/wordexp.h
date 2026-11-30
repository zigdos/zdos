#pragma once
#pragma GCC system_header
#ifndef _ZDOS_WORDEXP_H_
#define _ZDOS_WORDEXP_H_

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Words split at blanks, with quotes, ~ and $NAME / ${NAME}, then
   wildcards; no command substitution (always as WRDE_NOCMD) and no
   arithmetic. \ escapes only blanks, quotes and the shell's special
   characters: elsewhere it stays, as in ZDOS paths. */
typedef struct {
    size_t we_wordc;
    char **we_wordv;
    size_t we_offs;
} wordexp_t;

#define WRDE_DOOFFS 0x01
#define WRDE_APPEND 0x02
#define WRDE_NOCMD 0x04
#define WRDE_REUSE 0x08
#define WRDE_SHOWERR 0x10
#define WRDE_UNDEF 0x20

#define WRDE_NOSPACE 1
#define WRDE_BADCHAR 2
#define WRDE_BADVAL 3
#define WRDE_CMDSUB 4
#define WRDE_SYNTAX 5

int wordexp(const char *words, wordexp_t *we, int flags);
void wordfree(wordexp_t *we);

#ifdef __cplusplus
}
#endif
#endif
