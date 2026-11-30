/* LITE.APP's header: a GUI program (EXPLORER opens no console for
 * it) and its version, meson.build's (LITE_MAJOR ... from build.sh),
 * expanded before ZDOS_FILE_VERSION's # */
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(ZDOS_PROGRAM_GUI);
#define LITE_FILE_VERSION(a, b, c) ZDOS_FILE_VERSION(a, b, c, 0)
#define LITE_FILE_VERSION_OF(a, b, c) LITE_FILE_VERSION(a, b, c)
LITE_FILE_VERSION_OF(LITE_MAJOR, LITE_MINOR, LITE_PATCH);
