#!/usr/bin/env python3
# Notepad++'s sources: "GROUP PATH" a line. Its own from its CMake list
# (src_files), Scintilla's (src, win32: not the DLL's entry) with its
# Boost regex search (boostregex), Lexilla's (lexers, lexlib, src).
#   sources.py TREE
import glob
import os
import re
import sys

tree = sys.argv[1]
src = os.path.join(tree, "PowerEditor", "src")
cmake = open(os.path.join(src, "CMakeLists.txt"), encoding="utf-8").read()
m = re.search(r"SET\(src_files(.*?)\)", cmake, re.S)
if not m:
    sys.exit("sources.py: no src_files in CMakeLists.txt")
for name in m.group(1).split():
    if name.endswith((".cpp", ".c")):
        print("npp", os.path.normpath(os.path.join(src, name)))


def each(group, pattern, skip=()):
    for path in sorted(glob.glob(os.path.join(tree, pattern))):
        if os.path.basename(path) not in skip:
            print(group, path)


each("sci", "scintilla/src/*.cxx")
each("sci", "scintilla/win32/*.cxx", skip=("ScintillaDLL.cxx",))
each("sci", "boostregex/*.cxx")
each("lex", "lexilla/src/*.cxx")
each("lex", "lexilla/lexlib/*.cxx")
each("lex", "lexilla/lexers/*.cxx")
