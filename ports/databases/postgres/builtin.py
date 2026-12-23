#!/usr/bin/env python3
# builtin.py NM ARCHIVE... > zdos_builtin.c: the table of the modules
# linked into postgres (zdos_modules.c). lib<NAME>.a is module NAME;
# its global functions by name, _PG_init and Pg_magic_func under
# the names Makefile.shlib gave them (zdos_<NAME>_...).
import os
import subprocess
import sys

nm, archives = sys.argv[1], sys.argv[2:]
modules = []
for a in archives:
    name = os.path.basename(a)[3:-2]
    out = subprocess.run([nm, "--defined-only", "-g", a], capture_output=True, text=True, check=True).stdout
    syms = sorted({line.split()[2] for line in out.splitlines() if len(line.split()) == 3 and line.split()[1] == "T"})
    modules.append((name, syms))

print("/* Made by ports/databases/postgres/builtin.py */")
print("#include <stddef.h>")
print("typedef struct { const char *name; void *address; } ZdosModuleSym;")
print("typedef struct { const char *module; const ZdosModuleSym *syms; } ZdosModule;")
for name, syms in modules:
    for s in syms:
        print(f"extern char {s}[];")
    print(f"static const ZdosModuleSym m_{name}[] = {{")
    for s in syms:
        shown = {f"zdos_{name}__PG_init": "_PG_init", f"zdos_{name}_Pg_magic_func": "Pg_magic_func"}.get(s, s)
        print(f'    {{"{shown}", {s}}},')
    print("    {NULL, NULL}};")
print("const ZdosModule zdos_module_table[] = {")
for name, _ in modules:
    print(f'    {{"{name}", m_{name}}},')
print("    {NULL, NULL}};")
