/* PYTHON.ZDL's export table, from this CPU's python.def */
#include <stdlib.h>

/* A slot whose name another CPU's build has */
void _Py_zdos_missing(void) {
    abort();
}

#define ZDOS_EXPORTS_DECLARE
#define ZDOS_EXPORTS "python.def"
#include "zdos_exports.h"
