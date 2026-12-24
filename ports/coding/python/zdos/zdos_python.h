/* ZDOS settings, included at the end of pyconfig.h */
#ifndef ZDOS_PYTHON_H
#define ZDOS_PYTHON_H

#include <stddef.h>

/* zdos_python.c: ZDOS's paths in their own form, "C:\DOCS", in
   PYTHON.ZDL (_Py_ZDOS_CORE), not in the modules built for it: */
#ifdef _Py_ZDOS_CORE
char *_Py_zdos_getcwd(char *buf, size_t size);
char *_Py_zdos_realpath(const char *path, char *resolved);
char *_Py_zdos_program_path(const char *path);
#define getcwd _Py_zdos_getcwd
#define realpath _Py_zdos_realpath
#endif

/* Paths as on Windows: C:\DOCS\X.PY, / too; lists ;-separated, as
   ZDOS's PATH: */
#define SEP L'\\'
#define ALTSEP L'/'
#define DELIM L';'

/* Every program has a 1 MiB stack and the C library can't tell
   where it is. Threads get as much, and Python guesses the end
   from that, less what is in use when it starts. */
#define THREAD_STACK_SIZE 0x100000
#define _Py_LINKER_THREAD_STACK_SIZE 0xF0000

/* sigset_t arguments (os.posix_spawn's setsigmask and setsigdef,
   which subprocess passes): Python takes them only with sigwait,
   which the C library lacks; posix_spawn has them. */
#define HAVE_SIGSET_T 1

#endif
