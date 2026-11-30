#!/usr/bin/env python3
# Notepad3's version (its changelog's first "Version 7.26.602.1"):
# its VersionEx.h from Versions/VersionEx.h.tpl, as Version.ps1 makes
# it (versionex.h too: Notepad3.ver's spelling), and the program's
# ZDOS version (version.c: each part 0-255, so 602, June 2nd, as 6.2).
#   version.py TREE OUTDIR
import os
import re
import sys

tree, out = sys.argv[1], sys.argv[2]
changes = open(os.path.join(tree, "Build", "Changes.txt"), encoding="utf-8", errors="replace").read()
m = re.search(r"^Version (\d+)\.(\d+)\.(\d+)\.(\d+)", changes, re.M)
if not m:
    sys.exit("version.py: no version in Build/Changes.txt")
major, minor, revis, build = m.groups()


def version_of(path, default):
    p = os.path.join(tree, path)
    return open(p).read().strip() if os.path.exists(p) else default


values = {
    "APPNAME": "Notepad3", "MAJOR": major, "MINOR": minor, "MAINT": revis, "BUILD": build,
    "SCIVER": version_of("scintilla/version.txt", "0"), "LXIVER": version_of("lexilla/version.txt", "0"),
    "PCRE2VER": version_of("scintilla/pcre2/version.txt", "0.0"),
    "UCHARDETVER": version_of("src/uchardet/version.txt", "0.0.0"),
    "TINYEXPRVER": version_of("src/tinyexprcpp/version.txt", "0.0.0"),
    "UTHASHVER": version_of("src/uthash/version.txt", "0.0.0"),
    "VERPATCH": "", "COMMITID": "zdos",
}
text = open(os.path.join(tree, "Versions", "VersionEx.h.tpl"), encoding="utf-8").read()
for k, v in values.items():
    text = text.replace("$%s$" % k, v)
os.makedirs(out, exist_ok=True)
for name in ("VersionEx.h", "versionex.h"):
    with open(os.path.join(out, name), "w", encoding="utf-8") as f:
        f.write(text)
month, day = divmod(int(revis), 100)
with open(os.path.join(out, "version.c"), "w") as f:
    f.write('/* Notepad3.APP\'s version: %s.%s.%s.%s (version.py) */\n#include "zdos.h"\n' % (major, minor, revis, build))
    f.write("ZDOS_FILE_VERSION(%d, %d, %d, %d);\n" % (int(major), int(minor), month, day))
