/* 7zFM.APP's version: 7-Zip's (7zVersion.h) */
#include "zdos.h"
#include "7zVersion.h"

#define ZDOS_7Z_VERSION(a, b, c) ZDOS_FILE_VERSION(a, b, c, 0)
#define ZDOS_7Z_VERSION_OF(a, b, c) ZDOS_7Z_VERSION(a, b, c)
ZDOS_7Z_VERSION_OF(MY_VER_MAJOR, MY_VER_MINOR, MY_VER_BUILD);
