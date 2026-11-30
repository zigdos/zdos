# 7-Zip's nmake makefile (a bundle's) as the list of sources it builds
# and the -D flags it adds: !include followed, $(X) expanded, the
# group -> folder rules of 7zip.mak applied. !IF branches: the ELSE
# ones (no assembler, x64 / no special CPU).
import os, re, sys
bundle = os.path.abspath(sys.argv[1])
vars = {"O": "O", "PLATFORM": "x64"}
def expand(s):
    for _ in range(10):
        s2 = re.sub(r"\$\(([A-Za-z0-9_]+)\)", lambda m: vars.get(m.group(1), ""), s)
        if s2 == s: break
        s = s2
    return s
def parse(path):
    lines = open(path, errors="replace").read().replace("\\\r\n", " ").replace("\\\n", " ").splitlines()
    stack = []  # True: taking lines
    for raw in lines:
        line = raw.strip()
        low = line.lower()
        if low.startswith("!if"):
            stack.append(False if not low.startswith("!ifndef") else True); continue
        if low.startswith("!else"):
            if stack: stack[-1] = not stack[-1]
            continue
        if low.startswith("!endif"):
            if stack: stack.pop()
            continue
        if not all(stack): continue
        if low.startswith("!include"):
            inc = line.split(None, 1)[1].strip().strip('"')
            p = os.path.normpath(os.path.join(bundle, expand(inc).replace("\\", "/")))
            if os.path.exists(p): parse(p)
            continue
        m = re.match(r"^([A-Za-z0-9_]+)\s*=(.*)$", line)
        if m:
            vars[m.group(1)] = expand(m.group(2)).strip()
parse(os.path.join(bundle, "makefile"))
parse(os.path.normpath(os.path.join(bundle, "../../7zip.mak")))
rules = {}
for line in open(os.path.normpath(os.path.join(bundle, "../../7zip.mak"))):
    m = re.match(r"^\$\(([A-Z0-9_]+)\):\s*(\S+)\$\(\*B\)\.(cpp|c)", line)
    if m: rules[m.group(1)] = (m.group(2), m.group(3))
out = []
for group, (folder, ext) in rules.items():
    for obj in re.findall(r"O\\([A-Za-z0-9_]+)\.obj", vars.get(group, "")):
        p = os.path.normpath(os.path.join(bundle, folder.replace("\\", "/"), obj + "." + ext))
        if os.path.exists(p): out.append(p)
        else: print("missing", p, file=sys.stderr)
print("DEFS", " ".join(re.findall(r"-D\S+", vars.get("CFLAGS", ""))))
for p in sorted(set(out)): print(p)
