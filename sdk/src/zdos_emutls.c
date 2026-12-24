/* thread_local in libraries (.ZDL): they have no block at the thread
 * pointer, so zdos-cc --zdl compiles them with -femulated-tls, and each
 * variable is found through __emutls_get_address: per thread, an array
 * of blocks under one pthread key (in a library: the program's keys). */
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

/* The compiler's control block of a variable */
typedef struct {
    uintptr_t size;
    uintptr_t align;
    uintptr_t index; /* 1 and up once numbered; 0: not yet */
    const void *value; /* its initial bytes; NULL: zeros */
} emutls_control;

typedef struct {
    uintptr_t count;
    void *blocks[];
} emutls_array;

static pthread_mutex_t emutls_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_key_t emutls_key;
static uintptr_t emutls_count;

static void emutls_free(void *p) {
    emutls_array *a = p;
    for (uintptr_t i = 0; i < a->count; i++) free(a->blocks[i]);
    free(a);
}

static uintptr_t emutls_index(emutls_control *c) {
    uintptr_t i = __atomic_load_n(&c->index, __ATOMIC_ACQUIRE);
    if (i != 0) return i;
    pthread_mutex_lock(&emutls_lock);
    i = c->index;
    if (i == 0) {
        if (emutls_count == 0 && pthread_key_create(&emutls_key, emutls_free) != 0) abort();
        i = ++emutls_count;
        __atomic_store_n(&c->index, i, __ATOMIC_RELEASE);
    }
    pthread_mutex_unlock(&emutls_lock);
    return i;
}

void *__emutls_get_address(emutls_control *c) {
    uintptr_t i = emutls_index(c);
    emutls_array *a = pthread_getspecific(emutls_key);
    if (a == NULL || a->count < i) {
        uintptr_t n = i + 16;
        emutls_array *b = realloc(a, sizeof(emutls_array) + n * sizeof(void *));
        if (b == NULL) abort();
        memset(b->blocks + (a != NULL ? b->count : 0), 0, (n - (a != NULL ? b->count : 0)) * sizeof(void *));
        b->count = n;
        a = b;
        pthread_setspecific(emutls_key, a);
    }
    void *v = a->blocks[i - 1];
    if (v == NULL) {
        uintptr_t align = c->align < sizeof(void *) ? sizeof(void *) : c->align;
        v = aligned_alloc(align, (c->size + align - 1) / align * align);
        if (v == NULL) abort();
        if (c->value != NULL) memcpy(v, c->value, c->size);
        else memset(v, 0, c->size);
        a->blocks[i - 1] = v;
    }
    return v;
}
