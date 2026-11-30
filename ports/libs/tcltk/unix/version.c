/* The version for ZDOS: Tcl's (tcl.h), expanded before
 * ZDOS_FILE_VERSION's # */
#include <tcl.h>
#include "zdos.h"

#define TCL_FILE_VERSION(a, b, c) ZDOS_FILE_VERSION(a, b, c, 0)
#define TCL_FILE_VERSION_OF(a, b, c) TCL_FILE_VERSION(a, b, c)
TCL_FILE_VERSION_OF(TCL_MAJOR_VERSION, TCL_MINOR_VERSION, TCL_RELEASE_SERIAL);
