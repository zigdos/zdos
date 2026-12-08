#!/usr/bin/env python3
# zlint (tools/zlint.zig) over ZDOS's Zig sources: no array copied
# whole on each use; its warnings (slow calls and long loops with
# interrupts off or a lock taken) are listed, not failed.
#   zlint-tests.py   on the host, no QEMU; needs Zig 0.14
# Results: build/zlint/RESULTS.txt.
import os
import subprocess
import sys

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
OUT = os.path.join(ROOT, "build", "zlint")
os.makedirs(OUT, exist_ok=True)
p = subprocess.run(["zig", "run", "tools/zlint.zig"], cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
with open(os.path.join(OUT, "RESULTS.txt"), "w") as f:
    f.write(p.stdout)
print(p.stdout, end="")
sys.exit(p.returncode)
