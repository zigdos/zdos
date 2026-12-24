/* A library's export table (docs/ZDL.md)
 * from a list of X(function) lines, in slot order (only ever
 * add at the end), and D(variable) for data:
 * #define ZDOS_EXPORTS "exports.def"
 * #include "zdos_exports.h" gives zdos_library: the slot
 * count, then the functions. The list is looked for on the
 * include path (-I its folder). ZDOS_EXPORTS_DECLARE:
 * each declared as void f(void) first, when no header of the
 * library is included (only the addresses are taken).
 * zdos-stubs makes the import stubs from the same list. */
#include <stdint.h>

#ifdef ZDOS_EXPORTS_DECLARE
#define X(f) extern void f(void);
#define D(v) extern char v;
#include ZDOS_EXPORTS
#undef X
#undef D
#endif

#define X(f) +1
#define D(v) +1
enum { zdos_exports_count_ = 0
#include ZDOS_EXPORTS
};
#undef X
#undef D

/* After the slots (past what the count covers, so no reader
 * sees them): ZNAM and the list itself, the functions' names for
 * KERNEL.ZDL's GetProcAddress (Win32 programs' own DLLs) */
#define X(f) "X(" #f ")\n"
#define D(v) "X(" #v ")\n"
static const char zdos_exports_names_[] =
#include ZDOS_EXPORTS
    "";
#undef X
#undef D

#define X(f) (const void *)f,
#define D(v) (const void *)&v,
const void *const zdos_library[] = {
    (const void *)(uintptr_t)zdos_exports_count_,
#include ZDOS_EXPORTS
    (const void *)(uintptr_t)0x4D414E5AU, /* "ZNAM" */
    zdos_exports_names_,
};
#undef X
#undef D
