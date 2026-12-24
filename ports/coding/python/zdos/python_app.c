/* python.app: Python itself is PYTHON.ZDL */
#include "patchlevel.h"
#include "zdos.h"

#define PY_FILE_VERSION(a, b, c) ZDOS_FILE_VERSION(a, b, c, 0)
#define PY_FILE_VERSION_OF(a, b, c) PY_FILE_VERSION(a, b, c)
PY_FILE_VERSION_OF(PY_MAJOR_VERSION, PY_MINOR_VERSION, PY_MICRO_VERSION);
ZDOS_API_VERSION(2);

char *_Py_zdos_program_path(const char *path);
int Py_BytesMain(int argc, char **argv);

int main(int argc, char **argv) {
    argv[0] = _Py_zdos_program_path(argv[0]);
    return Py_BytesMain(argc, argv);
}
