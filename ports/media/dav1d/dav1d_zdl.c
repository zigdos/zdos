/* Export table of DAV1D.ZDL, in the order of exports.def */
#include "zdos.h"
/* expanded before the # in ZDOS_FILE_VERSION: */
#define VERSION_OF(a, b, c) ZDOS_FILE_VERSION(a, b, c, 0)
VERSION_OF(ZDOS_DAV1D_MAJOR, ZDOS_DAV1D_MINOR, ZDOS_DAV1D_PATCH);

#define ZDOS_EXPORTS "exports.def"
#define ZDOS_EXPORTS_DECLARE 1
#include "zdos_exports.h"
