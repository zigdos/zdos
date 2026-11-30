#!/usr/bin/env python3
# Notepad3's C defines functions "inline" (not static): Microsoft's
# compiler makes each one a mergeable copy where it's used, C99 none
# (only in a file that also declares it extern). So, in OUTDIR:
#  - a header's: inline-HEADER.c, the header and its functions' extern
#    declarations (each function once: two headers have a clampi, never
#    included together);
#  - a .c file's: a file of its name, it included and the declarations
#    (compiled instead of it).
# Lines out: "header FILE.c" or "instead SOURCE.c FILE.c".
#   inline.py TREE OUTDIR
import os
import re
import sys

tree, outdir = sys.argv[1], sys.argv[2]
src = os.path.join(tree, "src")
skip = ("Config/doc", "uchardet", "Config/SimpleIni")
define = re.compile(r"^[ \t]*(?:inline|__inline)[ \t]+([^;{}()#]*?)\b([A-Za-z_]\w*)[ \t]*\([^;{]*\)[ \t\r\n]*\{", re.M)
os.makedirs(outdir, exist_ok=True)
seen = set()
for path, _, files in sorted(os.walk(src)):
    for f in sorted(files):
        full = os.path.join(path, f)
        rel = os.path.relpath(full, src).replace(os.sep, "/")
        if rel.startswith(skip) or not f.endswith((".h", ".c")):
            continue
        text = open(full, encoding="utf-8", errors="replace").read()
        # C++ only: not for C
        if f.endswith(".h") and re.search(r"^\s*(?:class|template|namespace)\b", text, re.M) and "__cplusplus" not in text:
            continue
        found = [n for n in dict.fromkeys(m.group(2) for m in define.finditer(text) if "static" not in m.group(1))
                 if f.endswith(".c") or n not in seen]
        if not found:
            continue
        externs = "".join("extern __typeof__(%s) %s;\n" % (n, n) for n in found)
        if f.endswith(".h"):
            seen.update(found)
            out = os.path.join(outdir, "inline-" + re.sub(r"\W", "_", rel[:-2]) + ".c")
            body = '#include "TypeDefs.h"\n#include "%s"\n' % rel
            print("header", out)
        else:
            out = os.path.join(outdir, f)
            body = '#include "%s"\n' % os.path.abspath(full)
            print("instead", full, out)
        with open(out, "w") as o:
            o.write("/* %s's inline functions, their definitions (inline.py) */\n%s%s" % (rel, body, externs))
