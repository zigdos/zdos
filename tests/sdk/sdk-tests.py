#!/usr/bin/env python3
# The SDK at run time: a program per suite, typed at the prompt; its
# results (st.h) on the serial console and in RESULTS.TXT.
#   LIBC      the C library
#   CXXPATH   std::filesystem with ZDOS paths
#   UNIXSOCK  AF_UNIX stream sockets
#   ZDL       libraries: data imports, thread_local, dlopen, descriptors
#   sdk-tests.py [SUITE...]   metal x86_64; any edition (tests/common.py)
#   ZDOS_EDITION=bios ZDOS_ARCH=x86 python3 tests/sdk/sdk-tests.py
# Needs the edition built. Results: build/sdk-tests-<edition>/RESULTS.md.
import os
import re
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
import common as h  # noqa: E402


OUT = h.suite_dir("sdk-tests")
DISK = os.path.join(OUT, "test.img")
MIB = 2048
PART_START, PART_SECTORS = 2048, 32 * MIB
SUITES = [("LIBC", "libc.c"), ("CXXPATH", "cxxpath.cpp"), ("UNIXSOCK", "unixsock.c"), ("ZDL", "zdl.c")]
LIMIT = 3  # minutes a suite may take (emulated: SLOW times)


def build(suites):
    arch = "x86" if h.EDITION == "bios" else h.ARCH
    cc = os.path.join(h.ROOT, "sdk/bin/zdos-cc")
    for name, src in suites:
        extra = []
        # ZDL's library and its import stubs first:
        if name == "ZDL":
            for cmd in ([cc, f"--arch={arch}", f"-I{HERE}", os.path.join(HERE, "zdllib.c"), "-o",
                         os.path.join(OUT, "ZDLLIB.ZDL")],
                        [os.path.join(h.ROOT, "sdk/bin/zdos-stubs"), f"--arch={arch}", "ZDLLIB",
                         os.path.join(HERE, "zdllib.def"), os.path.join(OUT, "libzdllib.a")]):
                r = subprocess.run(cmd, capture_output=True, text=True)
                if r.returncode != 0:
                    sys.exit(f"ZDLLIB.ZDL not built:\n{r.stderr}")
            # ZDLCELL.ZDL: ZDLLIB's data through cells and its GOT
            for cmd in ([os.path.join(h.ROOT, "sdk/bin/zdos-stubs"), f"--arch={arch}", "--cells", "ZDLLIB",
                         os.path.join(HERE, "zdllib.def"), os.path.join(OUT, "libzdllib-cells.a")],
                        # (GOT loads the linker keeps: x86's assembler
                        # marks them relaxable)
                        [cc, f"--arch={arch}", f"-I{HERE}", "-fno-direct-access-external-data",
                         *(["-Wa,-mrelax-relocations=no"] if arch in ("x86", "x86_64") else []),
                         os.path.join(HERE, "zdlcell.c"), os.path.join(OUT, "libzdllib-cells.a"),
                         os.path.join(OUT, "libzdllib.a"), "-o", os.path.join(OUT, "ZDLCELL.ZDL")],
                        [os.path.join(h.ROOT, "sdk/bin/zdos-stubs"), f"--arch={arch}", "ZDLCELL",
                         os.path.join(HERE, "zdlcell.def"), os.path.join(OUT, "libzdlcell.a")]):
                r = subprocess.run(cmd, capture_output=True, text=True)
                if r.returncode != 0:
                    sys.exit(f"ZDLCELL.ZDL not built:\n{r.stderr}")
            extra = [os.path.join(OUT, "libzdllib.a"), os.path.join(OUT, "libzdlcell.a")]
        r = subprocess.run([cc, f"--arch={arch}", os.path.join(HERE, src), *extra,
                            "-o", os.path.join(OUT, name + ".APP")], capture_output=True, text=True)
        if r.returncode != 0:
            sys.exit(f"{src} not built:\n{r.stderr}")


def make_disk(suites):
    part = os.path.join(OUT, "sdk.part")
    h.mkfs(part, "32", PART_SECTORS // 2, "ZSDKTEST")
    for name, _ in suites:
        h.run("mcopy", "-o", "-i", part, os.path.join(OUT, name + ".APP"), f"::/{name}.APP")
        # ZDL's library by name beside it, by path in DEEP:
        if name == "ZDL":
            lib = os.path.join(OUT, "ZDLLIB.ZDL")
            text = os.path.join(OUT, "TEXT.TXT")
            with open(text, "w") as f:
                f.write("hello world")
            h.run("mmd", "-i", part, "::/DEEP")
            h.run("mcopy", "-o", "-i", part, lib, "::/ZDLLIB.ZDL")
            h.run("mcopy", "-o", "-i", part, os.path.join(OUT, "ZDLCELL.ZDL"), "::/ZDLCELL.ZDL")
            h.run("mcopy", "-o", "-i", part, lib, "::/DEEP/a_rather_long_name.cp314-test.zdl")
            h.run("mcopy", "-o", "-i", part, text, "::/DEEP/TEXT.TXT")
    h.gpt_from_parts(DISK, PART_START + PART_SECTORS + MIB, [(part, PART_START, PART_SECTORS, h.TYPE_BASIC)])
    os.remove(part)


def results_file():
    # RESULTS.TXT on the test disk ("" before there is one)
    r = subprocess.run(["mtype", "-i", f"{DISK}@@{PART_START * 512}", "::/RESULTS.TXT"], capture_output=True,
                       text=True, errors="replace")
    return r.stdout if r.returncode == 0 else ""


def summary(name, text):
    found = None
    for ln in text.splitlines():
        m = re.match(rf"^{name} (PASS \d+|FAIL \d+ of \d+.*)$", ln.strip())
        if m:
            found = m.group(1)
    return found


def main():
    wanted = {a.upper() for a in sys.argv[1:]}
    suites = [s for s in SUITES if not wanted or s[0] in wanted]
    h.require_system()
    shutil.rmtree(OUT, ignore_errors=True)
    os.makedirs(OUT)
    build(suites)
    make_disk(suites)
    sock = os.path.join(OUT, "mon.sock")
    console = os.path.join(OUT, "console.txt")
    args = h.machine_args(sock, DISK, OUT) + ["-serial", f"file:{console}"]
    proc = subprocess.Popen(args, cwd=h.ROOT, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        mon = h.Monitor(sock)
        time.sleep(h.BOOT_WAIT)
        for name, _ in suites:
            for ch in f"{h.TEST_LETTER}:\\{name}":
                mon.cmd("sendkey " + h.key_name(ch))
            mon.cmd("sendkey ret")
            deadline = time.time() + LIMIT * 60 * h.SLOW
            while time.time() < deadline:
                time.sleep(1)
                with open(console, errors="replace") as f:
                    if summary(name, f.read()) or summary(name, results_file()):
                        break
        mon.cmd("quit")
    finally:
        time.sleep(2)
        if proc.poll() is None:
            proc.kill()
        proc.wait()
    with open(console, errors="replace") as f:
        serial = f.read()
    # the file when the edition has no serial console:
    saved = results_file()
    text = saved if any(summary(n, saved) for n, _ in suites) else serial
    passed = 0
    lines = []
    for name, _ in suites:
        got = summary(name, text) or "no result (crashed or timed out)"
        passed += got.startswith("PASS")
        lines.append(f"{'PASS' if got.startswith('PASS') else 'FAIL'} {name}: {got}")
        lines += ["    " + ln.strip()[len(name) + 1:] for ln in text.splitlines() if ln.startswith(name + " FAIL ")
                  and " of " not in ln.split(":")[0]]
    with open(os.path.join(OUT, "RESULTS.md"), "w") as f:
        f.write(f"# SDK: {h.NAME}\n\n{passed} of {len(suites)} suites passed\n\n")
        f.write("".join(f"- {ln}\n" for ln in lines))
    print(f"{h.NAME}: {passed} of {len(suites)} suites passed")
    print("\n".join("  " + ln for ln in lines))
    sys.exit(0 if passed == len(suites) else 1)


if __name__ == "__main__":
    main()
