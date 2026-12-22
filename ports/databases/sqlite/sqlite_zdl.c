/* SQLITE.ZDL: SQLite as a library (a copy per program: SQLite has globals).
 * Its export table: the slot count, SQLite's own sqlite3_api_routines (the
 * table loadable extensions get; it only grows at its end), then the few
 * functions it lacks (extras.def). The import stubs (sqlite3.funcs, made by
 * build.sh) call sqlite3_open & co by name. One compile unit: the
 * amalgamation (build.sh's copy, with pthread mutexes), then the file
 * layer and the table. */
#include "sqlite3_zdos.c"
#include "os_zdos.c"

/* Doubles by pointer: for callers that pass no floating-point
 * arguments (Go's syscall.SyscallN) */
int zdos_sqlite3_bind_double(sqlite3_stmt *s, int i, const double *v) {
    return sqlite3_bind_double(s, i, *v);
}

void zdos_sqlite3_column_double(sqlite3_stmt *s, int i, double *out) {
    *out = sqlite3_column_double(s, i);
}

/* The version for ZDOS: VERSION's (build.sh), expanded before
 * ZDOS_FILE_VERSION's # */
#include "zdos.h"
#define ZDL_VERSION(a, b, c) ZDOS_FILE_VERSION(a, b, c, 0)
#define ZDL_VERSION_OF(a, b, c) ZDL_VERSION(a, b, c)
ZDL_VERSION_OF(ZDOS_SQLITE_MAJOR, ZDOS_SQLITE_MINOR, ZDOS_SQLITE_PATCH);

#define X(f) +1
enum { zdos_sqlite_extras = 0
#include "extras.def"
};
#undef X

struct zdos_sqlite_table {
    uintptr_t slots;
    sqlite3_api_routines api;
    void *extras[zdos_sqlite_extras];
    /* past the slots: "ZNAM" and the names, as zdos_exports.h has them */
    uintptr_t names_magic;
    const char *names;
};

static const char zdos_sqlite_names[] =
#include "sqlite3_names.h" /* made by build.sh from sqlite3.funcs */
    ;

/* Filled in by zdos_sqlite_start: sqlite3Apis is no constant C can copy
 * at compile time. ZDOS hands the table out only after the start has run. */
struct zdos_sqlite_table zdos_library;

__attribute__((constructor)) static void zdos_sqlite_start(void) {
    zdos_library.slots = sizeof(sqlite3_api_routines) / sizeof(void *) + zdos_sqlite_extras;
    memcpy(&zdos_library.api, &sqlite3Apis, sizeof sqlite3Apis);
    int i = 0;
#define X(f) zdos_library.extras[i++] = (void *)f;
#include "extras.def"
#undef X
    zdos_library.names_magic = 0x4D414E5AU;
    zdos_library.names = zdos_sqlite_names;
}
