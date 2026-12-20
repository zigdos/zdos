#!/usr/bin/env python3
# FREETYPE.ZDL (libs/freetype) on the host, no QEMU:
# - layout: its types and those of apps/zdos/freetype.zig against the
#   headers in sdk/include/freetype2 (sizes, offsets, constants),
#   for x86, x86_64, arm64, and riscv64;
# - compare: against FreeType built from its sources (FREETYPE_SRC,
#   else $ZDOS_PORTS_SRC/freetype, else ../freetype) on the fonts in
#   FREETYPE_FONTS (else $ZDOS_PORTS_SRC/TTF): metrics, outlines,
#   bitmaps, strikes; skipped without the sources.
#   freetype-tests.py
# Results: build/freetype-tests/RESULTS.txt; failures:
# a layout that differs, or compare not running through.
import glob
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", ".."))
OUT = os.path.join(ROOT, "build", "freetype-tests")
SRC_ROOT = os.environ.get("ZDOS_PORTS_SRC", os.path.dirname(ROOT))
FT = os.environ.get("FREETYPE_SRC", os.path.join(SRC_ROOT, "freetype"))
TARGETS = {"x86": ["-target", "x86-freestanding", "-mcpu=i686"], "x86_64": ["-target", "x86_64-freestanding"],
           "arm64": ["-target", "aarch64-freestanding"], "riscv64": ["-target", "riscv64-freestanding"]}
os.makedirs(OUT, exist_ok=True)
log = []
failed = 0


def run(cmd, env=None):
    p = subprocess.run(cmd, cwd=ROOT, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    return p.returncode, p.stdout


# LAYOUT
for arch, target in TARGETS.items():
    common = ["zig", "build-obj", "-fno-emit-bin", "--cache-dir", os.path.join(OUT, "zig-cache"), *target,
              "-D__zdos__=1", "-Isdk/compat", "-Isdk/src", "-Isdk/include/freetype2"]
    checks = {
        "library": common + ["--dep", "types", "-Mroot=tests/freetype/layout-lib.zig", "-Mtypes=libs/freetype/types.zig"],
        "apps/zdos/freetype.zig": common + ["--dep", "freetype", "-Mroot=tests/freetype/layout-client.zig", "--dep", "abi",
                                            "-Mfreetype=apps/zdos/freetype.zig", "-Mabi=src/kernel/abi.zig"],
    }
    for what, cmd in checks.items():
        code, text = run(cmd)
        line = f"layout {arch} {what}: {'ok' if code == 0 else 'DIFFERS'}"
        log.append(line + ("" if code == 0 else "\n" + text))
        failed += code != 0

# COMPARE
if not os.path.isfile(os.path.join(FT, "include", "ft2build.h")):
    log.append(f"compare: skipped, no FreeType sources in {FT}")
else:
    fonts = os.environ.get("FREETYPE_FONTS", "").split() or sorted(
        glob.glob(os.path.join(SRC_ROOT, "TTF", "**", "*.[to]tf"), recursive=True))[:12]
    env = dict(os.environ, FREETYPE_SRC=FT)
    code, text = run(["bash", os.path.join(HERE, "compare.sh"), *fonts], env)
    log.append(f"compare: {len(fonts)} fonts, exit {code}\n{text}")
    failed += code != 0

with open(os.path.join(OUT, "RESULTS.txt"), "w") as f:
    f.write("\n".join(log) + "\n")
print("\n".join(log))
sys.exit(1 if failed else 0)
