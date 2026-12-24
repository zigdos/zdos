/* Start-up of C libraries (.ZDL, sdk/linkers/lib-*.ld), in
 * place of zdos_crt0.c: zdos_library_init sets zdos, loads the
 * libraries this one imports and runs its global constructors.
 * Run once per load. A program's C runtime found in
 * threads->local() becomes this library's host, unless the
 * library is shared: that one copy serves every program. */
#include <stdbool.h>
#include <stdint.h>
#include "zdos.h"
#include "zdos_internal.h"

typedef void (*zdos_init_fn)(void);
extern zdos_init_fn __init_array_start[];
extern zdos_init_fn __init_array_end[];

/* The library's header: flags at byte 64, 1 shared */
extern const unsigned char __zdos_header[];

/* Data cells (zdos-stubs --cells): 16 bytes, an imported table's
   variable and a slot. Each relocated word that points at one (a GOT
   entry, a pointer in data) gets the table's data instead. */
extern char __zdos_data_cells_start[], __zdos_data_cells_end[];
extern const char __rela_start[], __rela_end[];

static void fill_cells(void) {
    uintptr_t from = (uintptr_t)__zdos_data_cells_start, to = (uintptr_t)__zdos_data_cells_end;
    if (from == to) return;
    uintptr_t base = (uintptr_t)__zdos_header;
#if UINTPTR_MAX > 0xffffffffu
    const size_t size = 24; /* Elf64_Rela */
#else
    const size_t size = 8; /* Elf32_Rel */
#endif
    for (const char *r = __rela_start; r + size <= __rela_end; r += size) {
        uintptr_t *at = (uintptr_t *)(base + *(const uintptr_t *)r);
        uintptr_t v = *at;
        if (v < from || v >= to || (v - from) % 16 != 0) continue;
        const void *const *const *table = *(const void *const *const **)v;
        uintptr_t slot = ((const uintptr_t *)v)[1];
        *at = (uintptr_t)(*table)[slot];
    }
}

ZDOS_CALL bool zdos_library_init(const zdos_start *start) {
    zdos_init(start);
    zdos_library_one_copy = (__zdos_header[64] & 1) != 0;
    zdos_in_library = true;
    // The loading program's C runtime, if it offers one: threads, keys and
    // errno are then its (zdos_internal.h);
    // libraries this one imports get it too
    uintptr_t host = zdos->threads->local();
    if (!zdos_library_one_copy && host != 0 && *(const uint64_t *)host == ZDOS_RUNTIME_MAGIC) {
        zdos_runtime_host = (const zdos_runtime *)host;
        zdos_threads_started = true; /* the program's threads call in */
        // its descriptors too, from an SDK with the same table:
        if (zdos_runtime_host->fds_magic == ZDOS_FDS_MAGIC && zdos_runtime_host->fds_size == sizeof(zdos_fd_table)) {
            zdos_fds = zdos_runtime_host->fds;
            zdos_main_task = *zdos_runtime_host->main_task;
        }
    }
    if (!zdos_load_imports_offering(zdos_runtime_host != NULL ? NULL : zdos_imports_runtime())) return false;
    fill_cells();
    for (zdos_init_fn *f = __init_array_start; f < __init_array_end; ++f) {
        (*f)();
    }
    return true;
}
