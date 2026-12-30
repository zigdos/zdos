#!/usr/bin/env python3
# The Win32 libraries' suites, a program per library (wt.h: named
# cases, a line each), as programs use them:
#   text programs, typed at the prompt, results on the serial console:
#     KERNEL ADVAPI OLE SHELL SHLWAPI GDI GDIPLUS WINMM WS2 WININET
#     VERSION LEGACY DSOUND DDRAW D3D7 D3DXOF OPENGL DINPUT XINPUT
#   window suites under ZWIN (\SYSTEM\ZWIN D:\GUIRUN runs them; their
#   results in the test disk's RESULTS.TXT): USER COMCTL COMDLG
# The libraries' pure parts are zig build test's (libs/*/tests.zig).
#   win32-tests.py [SUITE...]   metal x86_64; any edition (tests/common.py)
#   ZDOS_EDITION=bios ZDOS_ARCH=x86 python3 tests/win32/win32-tests.py
# Needs the edition built (zig build x86_64, zig build x86) and the SDK.
# Results: build/win32-tests-<edition>/RESULTS.md.
import os
import re
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
import common as h  # noqa: E402


OUT = h.suite_dir("win32-tests")
DISK = os.path.join(OUT, "test.img")
MIB = 2048
PART_START, PART_SECTORS = 2048, 32 * MIB
# name, source, extra libraries
TEXT = [("KERNEL", "kernel.c", []), ("ADVAPI", "advapi.c", []), ("OLE", "ole.c", []), ("SHELL", "shell.c", []),
        ("SHLWAPI", "shlwapi.c", []), ("GDI", "gdi.c", []), ("GDIPLUS", "gdiplus.cpp", []), ("WINMM", "winmm.c", []),
        ("WS2", "ws2.c", ["-lws2"]), ("WININET", "wininet.c", ["-lws2"]), ("VERSION", "version.c", []),
        ("LEGACY", "legacy.c", []), ("DSOUND", "dsound.c", ["-ldsound"]), ("DDRAW", "ddraw.c", ["-lddraw"]), ("D3D7", "d3d7.c", ["-lddraw"]), ("D3DXOF", "d3dxof.c", ["-ld3dxof"]),
        ("OPENGL", "opengl.c", ["-lopengl32"]),
        ("DINPUT", "dinput.c", ["-ldinput"]), ("XINPUT", "xinput.c", ["-lxinput"])]
WINDOWS = [("USER", "user.c", []), ("COMCTL", "comctl.c", []), ("COMDLG", "comdlg.c", [])]
RUNNER = ("GUIRUN", "guirun.c", [])
# minutes a suite may take (emulated: SLOW times)
LIMIT = 3


def build(programs):
    arch = "x86" if h.EDITION == "bios" else h.ARCH
    for name, src, libs in programs:
        cc = os.path.join(h.ROOT, "sdk/bin/zdos-c++" if src.endswith(".cpp") else "sdk/bin/zdos-cc")
        r = subprocess.run([cc, f"--arch={arch}", "--win32", f"-I{os.path.join(h.ROOT, 'sdk/src')}",
                            os.path.join(HERE, src), *libs, "-o", os.path.join(OUT, name + ".APP")],
                           capture_output=True, text=True)
        if r.returncode != 0:
            sys.exit(f"{src} not built:\n{r.stderr}")


def make_disk(programs):
    part = os.path.join(OUT, "win32.part")
    h.mkfs(part, "32", PART_SECTORS // 2, "ZWIN32TS")
    for name, _, _ in programs:
        h.run("mcopy", "-o", "-i", part, os.path.join(OUT, name + ".APP"), f"::/{name}.APP")
    h.gpt_from_parts(DISK, PART_START + PART_SECTORS + MIB, [(part, PART_START, PART_SECTORS, h.TYPE_BASIC)])
    os.remove(part)


def results_file():
    # RESULTS.TXT on the test disk ("" before there is one)
    r = subprocess.run(["mtype", "-i", f"{DISK}@@{PART_START * 512}", "::/RESULTS.TXT"], capture_output=True,
                       text=True, errors="replace")
    return r.stdout if r.returncode == 0 else ""


def summary(name, text):
    # the suite's last line: "PASS n", "FAIL k of n", or None
    found = None
    for ln in text.splitlines():
        m = re.match(rf"^{name} (PASS \d+|FAIL \d+ of \d+.*)$", ln.strip())
        if m:
            found = m.group(1)
    return found


def type_line(mon, text):
    for ch in text:
        mon.cmd("sendkey " + h.key_name(ch))
    mon.cmd("sendkey ret")


def main():
    wanted = {a.upper() for a in sys.argv[1:]}
    text = [p for p in TEXT if not wanted or p[0] in wanted]
    windows = [p for p in WINDOWS if not wanted or p[0] in wanted]
    h.require_system()
    shutil.rmtree(OUT, ignore_errors=True)
    os.makedirs(OUT)
    programs = text + windows + ([RUNNER] if windows else [])
    build(programs)
    make_disk(programs)
    sock = os.path.join(OUT, "mon.sock")
    console = os.path.join(OUT, "console.txt")
    args = h.machine_args(sock, DISK, OUT) + ["-serial", f"file:{console}"]
    proc = subprocess.Popen(args, cwd=h.ROOT, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        mon = h.Monitor(sock)
        time.sleep(h.BOOT_WAIT)
        for name, _, _ in text:
            type_line(mon, f"{h.TEST_LETTER}:\\{name}")
            deadline = time.time() + LIMIT * 60 * h.SLOW
            while time.time() < deadline:
                time.sleep(1)
                with open(console, errors="replace") as f:
                    if summary(name, f.read()):
                        break
                # UEFI: results are not on the serial console:
                if h.EDITION == "uefi" and summary(name, results_file()):
                    break
        if windows:
            type_line(mon, f"\\SYSTEM\\ZWIN {h.TEST_LETTER}:\\GUIRUN")
            deadline = time.time() + (len(windows) * LIMIT + 1) * 60 * h.SLOW
            # pictures on the way, for a suite that hangs:
            shots = 0
            while time.time() < deadline and "GUIRUN DONE" not in results_file():
                time.sleep(3)
                if int(time.time()) % 20 < 3 and shots < 12:
                    shots += 1
                    h.shot(mon, OUT, f"windows-{shots:02}")
            h.shot(mon, OUT, "windows")
        mon.cmd("quit")
    finally:
        time.sleep(2)
        if proc.poll() is None:
            proc.kill()
        proc.wait()
    with open(console, errors="replace") as f:
        serial = f.read()
    saved = results_file()
    report = []
    passed = 0
    for name, _, _ in text + windows:
        got = summary(name, saved) or summary(name, serial) or "no result (crashed or timed out)"
        ok = got.startswith("PASS")
        passed += ok
        lines = [ln.strip() for ln in (saved or serial).splitlines() if ln.startswith(name + " ")]
        cases = [ln[len(name) + 1:] for ln in lines if ln.startswith(name + " FAIL ") and " of " not in ln.split(":")[0]]
        report.append((name, ok, got, cases))
    total = len(text) + len(windows)
    with open(os.path.join(OUT, "RESULTS.md"), "w") as f:
        f.write(f"# Win32 libraries: {h.NAME}\n\n{passed} of {total} suites passed\n\n")
        for name, ok, got, cases in report:
            f.write(f"- {'PASS' if ok else 'FAIL'} {name}: {got}\n")
            for c in cases:
                f.write(f"  - {c}\n")
    print(f"{h.NAME}: {passed} of {total} suites passed")
    for name, ok, got, cases in report:
        print(f"  {'PASS' if ok else 'FAIL'} {name}: {got}")
        for c in cases:
            print(f"      {c}")
    sys.exit(0 if passed == total else 1)


if __name__ == "__main__":
    main()
