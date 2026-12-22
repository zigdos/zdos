/* File version from DEF_VER in GIT-VERSION-GEN (build.sh passes it);
 * _OF expands the numbers before ZDOS_FILE_VERSION applies # */
#include "zdos.h"

#define GIT_FILE_VERSION(a, b, c) ZDOS_FILE_VERSION(a, b, c, 0)
#define GIT_FILE_VERSION_OF(a, b, c) GIT_FILE_VERSION(a, b, c)
GIT_FILE_VERSION_OF(ZDOS_GIT_MAJOR, ZDOS_GIT_MINOR, ZDOS_GIT_PATCH);
