/* The file version, from build.sh (FLARE_VER_*); twice, so that the
 * numbers are expanded before ZDOS_FILE_VERSION */
#include "zdos.h"

#define FLARE_FILE_VERSION(a, b, c) ZDOS_FILE_VERSION(a, b, c, 0)
#define FLARE_FILE_VERSION_OF(a, b, c) FLARE_FILE_VERSION(a, b, c)
FLARE_FILE_VERSION_OF(FLARE_VER_MAJOR, FLARE_VER_MINOR, FLARE_VER_PATCH);
