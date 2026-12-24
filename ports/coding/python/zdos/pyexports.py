# PYTHON.ZDL's export table and the header modules reach its data with:
#   pyexports.py LIST OUT_LIST INCLUDE OUT_H OBJECT...
# LIST (python.def): X(function) and D(data) lines in slot order; names the
# objects define and LIST lacks are added at its end, slots never move.
# OUT_LIST: LIST for this CPU, a name its objects lack (for another
# CPU) as _Py_zdos_missing.
# OUT_H (zdos_pydata.h): each data name the headers in INCLUDE declare
# as *__imp_name, a pointer the import stubs set.
import os
import re
import subprocess
import sys

lst, out_lst, include, out_h, objects = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5:]
api = re.compile(r'^(_?Py|PyInit_)')

kinds = {}
for obj in objects:
    text = subprocess.run(['readelf', '-sW', obj], check=True, capture_output=True, text=True).stdout
    for line in text.splitlines():
        f = line.split()
        if len(f) < 8 or not f[0].endswith(':'):
            continue
        typ, bind, ndx, name = f[3], f[4], f[6], f[7]
        if bind != 'GLOBAL' or ndx == 'UND' or not api.match(name):
            continue
        if typ == 'FUNC':
            kinds[name] = 'X'
        elif typ == 'OBJECT':
            kinds[name] = 'D'

old = []
if os.path.exists(lst):
    for line in open(lst):
        m = re.match(r'^([XD])\((\w+)\)\s*$', line)
        if m:
            old.append((m.group(1), m.group(2)))
have = {n for _, n in old}
new = sorted(n for n in kinds if n not in have)
if new or not os.path.exists(lst):
    with open(lst, 'a') as f:
        if not old:
            f.write("/* PYTHON.ZDL's table, slot 1 first; only ever add at the end */\n")
        for n in new:
            f.write(f'{kinds[n]}({n})\n')
    print(f'pyexports.py: {len(new)} names added to {lst}')

# The data's declarations: PyAPI_DATA(TYPE) NAME; or NAME[N];
decl = re.compile(r'PyAPI_DATA\(([^)]*)\)\s*(\w+)\s*(\[[^\]]*\])?\s*;')
types = {}
for d, _, files in os.walk(include):
    for fn in files:
        if fn.endswith('.h'):
            for m in decl.finditer(open(os.path.join(d, fn)).read()):
                types[m.group(2)] = (m.group(1).strip(), m.group(3) is not None)

with open(out_lst, 'w') as f:
    for k, n in old + [(kinds[n], n) for n in new]:
        f.write(f'{k}({n})\n' if n in kinds else 'X(_Py_zdos_missing)\n')

data = [n for k, n in old + [(kinds[n], n) for n in new] if k == 'D' and n in types and n in kinds]
with open(out_h, 'w') as f:
    f.write('/* PYTHON.ZDL\'s data, made by pyexports.py: each name as *__imp_name,\n'
            '   a pointer its import stubs set (zdos-stubs D(name)). Before the\n'
            '   headers, whose declarations then declare those pointers. */\n'
            '#ifndef ZDOS_PYDATA_H\n#define ZDOS_PYDATA_H\n')
    for n in data:
        f.write(f'#define {n} (*__imp_{n})\n')
    f.write('#endif\n')
