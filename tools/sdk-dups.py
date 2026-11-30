#!/usr/bin/env python3
# Names the SDK's Windows headers (sdk/win) declare twice: a function,
# a typedef or a struct, union or enum tag in more than one of them
# (each is to have one home; other headers include it).
# Not the POSIX ones (the standard repeats names: time_t in time.h
# and sys/types.h ...), nor names of both (Winsock's socket, POSIX's).
# Not counted: forwarders (headers that only include another), macros.
# Exit status 1 when there are any. Run from anywhere:
#   python3 tools/sdk-dups.py
import collections
import os
import re
import sys

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "sdk")
folders = ["win"]


def windows(name):
    return name.endswith(".h")

func = re.compile(r"^\s*(?:extern\s+)?(?:static\s+inline\s+)?(?:WIN\w*API\s+|STDAPI\w*\s+)?"
                  r"[A-Za-z_][\w\s\*]*?[\s\*](?:WINAPI\s+|APIENTRY\s+|CALLBACK\s+|STDMETHODCALLTYPE\s+)?\**"
                  r"([A-Za-z_]\w*)\s*\([^;{]*\)\s*(?:__asm__\([^)]*\)\s*)?[;{]")
typedef_end = re.compile(r"}\s*([A-Za-z_]\w*)\s*(?:,|;)")
typedef_simple = re.compile(r"^\s*typedef\s+[^;{(]*?\b([A-Za-z_]\w*)\s*(?:\[[^\]]*\])?\s*;")
typedef_fn = re.compile(r"^\s*typedef\s+[^;]*\(\s*(?:\w+\s+)?\*\s*([A-Za-z_]\w*)\s*\)\s*\(")
tag = re.compile(r"^\s*(?:typedef\s+)?(struct|union|enum)\s+([A-Za-z_]\w*)\s*{")
keywords = {"if", "while", "for", "switch", "return", "sizeof", "defined"}


def strip(text):
    text = re.sub(r"/\*.*?\*/", " ", text, flags=re.S)
    text = re.sub(r"//[^\n]*", "", text)
    # macros (their bodies span lines with \)
    return re.sub(r"^\s*#(?:[^\n]*\\\n)*[^\n]*", "", text, flags=re.M)


def forwarder(text):
    body = [l for l in strip(text).splitlines() if l.strip()]
    return not body


def names(text):
    out = set()
    clean = strip(text)
    # one declaration a line: a function's may span lines
    joined = re.sub(r",\s*\n\s*", ", ", clean)
    for line in joined.splitlines():
        m = func.match(line)
        if m and m.group(1) not in keywords and "typedef" not in line and not line.lstrip().startswith("return"):
            out.add("fn " + m.group(1))
        m = typedef_fn.match(line) or typedef_simple.match(line)
        if m:
            out.add("type " + m.group(1))
        m = tag.match(line)
        if m:
            out.add(m.group(1) + " " + m.group(2))
    for m in re.finditer(r"typedef\s+(?:struct|union|enum)[^{;]*{", clean):
        depth, i = 0, m.end() - 1
        while i < len(clean):
            depth += {"{": 1, "}": -1}.get(clean[i], 0)
            if depth == 0:
                break
            i += 1
        e = typedef_end.match(clean, i)
        if e:
            out.add("type " + e.group(1))
    return out


where = collections.defaultdict(set)
for folder in folders:
    base = os.path.join(root, folder)
    for path, _, files in os.walk(base):
        for f in files:
            if path != base or not windows(f):
                continue
            text = open(os.path.join(path, f), encoding="utf-8", errors="replace").read()
            if forwarder(text):
                continue
            rel = os.path.relpath(os.path.join(path, f), root)
            for n in names(text):
                where[n].add(rel)

found = 0
for n in sorted(where):
    files = sorted(where[n])
    if len(files) < 2:
        continue
    found += 1
    print(f"{n}: {', '.join(files)}")
print(f"{found} declared twice" if found else "none declared twice", file=sys.stderr)
sys.exit(1 if found else 0)
