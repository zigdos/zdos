#!/usr/bin/env python3
# Notepad++'s generated files: NppLibsVersion.h (Scintilla's, Lexilla's
# and Boost's versions, as NppLibsVersionH-generator.bat makes it),
# all.rc (its resource files, CMake's rcFiles, as one).
#   generated.py TREE OUTDIR
import os
import re
import sys

tree, out = sys.argv[1], sys.argv[2]
src = os.path.join(tree, "PowerEditor", "src")
os.makedirs(out, exist_ok=True)


def find(path, pattern):
    text = open(os.path.join(tree, path), encoding="utf-8", errors="replace").read()
    m = re.search(pattern, text, re.M)
    return m.group(1) if m else '"N/A"'


with open(os.path.join(out, "NppLibsVersion.h"), "w") as f:
    f.write("// NppLibsVersion.h (generated.py)\n")
    f.write("#define NPP_SCINTILLA_VERSION %s\n" % find("scintilla/win32/ScintRes.rc", r'#define VERSION_SCINTILLA (".*?")'))
    f.write("#define NPP_LEXILLA_VERSION %s\n" % find("lexilla/src/LexillaVersion.rc", r'#define VERSION_LEXILLA (".*?")'))
    f.write("#define NPP_BOOST_REGEX_VERSION %s\n" % find("boostregex/boost/version.hpp", r'#define BOOST_LIB_VERSION (".*?")'))

cmake = open(os.path.join(src, "CMakeLists.txt"), encoding="utf-8").read()
m = re.search(r"SET\(rcFiles(.*?)\)", cmake, re.S)
if not m:
    sys.exit("generated.py: no rcFiles in CMakeLists.txt")
with open(os.path.join(out, "all.rc"), "w") as f:
    f.write("// Notepad++'s resources as one (generated.py)\n")
    for name in m.group(1).split():
        f.write('#include "%s"\n' % os.path.normpath(os.path.join(src, name)))
