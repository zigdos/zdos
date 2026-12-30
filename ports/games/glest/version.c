/* The file version, from build.sh (GLEST_VER_*); twice, so that the
 * numbers are expanded before ZDOS_FILE_VERSION */
#include "zdos.h"

#define GLEST_FILE_VERSION(a, b, c) ZDOS_FILE_VERSION(a, b, c, 0)
#define GLEST_FILE_VERSION_OF(a, b, c) GLEST_FILE_VERSION(a, b, c)
GLEST_FILE_VERSION_OF(GLEST_VER_MAJOR, GLEST_VER_MINOR, GLEST_VER_PATCH);
