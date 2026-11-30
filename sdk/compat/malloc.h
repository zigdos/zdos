#pragma once
#pragma GCC system_header
#ifndef _ZDOS_MALLOC_H_
#define _ZDOS_MALLOC_H_

#include <stdlib.h>

#ifdef __cplusplus
extern "C" {
#endif

/* glibc's: aligned blocks (freed with free) and a block's size */
void *memalign(size_t alignment, size_t size);
void *valloc(size_t size);
size_t malloc_usable_size(void *ptr);
void *pvalloc(size_t size); /* whole pages */

/* ZDOS's heap keeps no statistics: zeros */
struct mallinfo {
    int arena, ordblks, smblks, hblks, hblkhd, usmblks, fsmblks, uordblks, fordblks, keepcost;
};
struct mallinfo mallinfo(void);

/* Windows' C library's: aligned blocks freed with _aligned_free */
static inline void *_aligned_malloc(size_t size, size_t alignment) { return memalign(alignment, size); }
static inline void _aligned_free(void *ptr) { free(ptr); }
/* as aligned as asked again (realloc's block may not be): */
static inline void *_aligned_realloc(void *ptr, size_t size, size_t alignment) {
    if (!ptr) return memalign(alignment, size);
    if (!size) { free(ptr); return 0; }
    void *to = memalign(alignment, size);
    if (!to) return 0;
    size_t had = malloc_usable_size(ptr);
    __builtin_memcpy(to, ptr, had < size ? had : size);
    free(ptr);
    return to;
}
#define _alloca __builtin_alloca

#ifdef __cplusplus
}
#endif
#endif
