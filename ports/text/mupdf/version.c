/* The version for ZDOS: MuPDF's (fitz/version.h), expanded before
 * ZDOS_FILE_VERSION's # */
#include "mupdf/fitz/version.h"
#include "zdos.h"

#define MUPDF_FILE_VERSION(a, b, c) ZDOS_FILE_VERSION(a, b, c, 0)
#define MUPDF_FILE_VERSION_OF(a, b, c) MUPDF_FILE_VERSION(a, b, c)
MUPDF_FILE_VERSION_OF(FZ_VERSION_MAJOR, FZ_VERSION_MINOR, FZ_VERSION_PATCH);
