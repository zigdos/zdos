#!/usr/bin/env python3
# File system drivers in .SYS files, on the BIOS edition
# (its system drive is FAT, so a copy can lose a driver): the ext2
# volume of data.img gets a letter once EXT2.SYS loads for it,
# and is listed but unreadable on a system without the file.
#   fsdriver-tests.py
# Needs the BIOS edition and its data disk: zig build x86 test-disks.
# Results: build/fsdriver-tests/RESULTS.md.
import os
import re
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
import common as h  # noqa: E402

h.only("bios-x86")

OUT = h.suite_dir("fsdriver-tests")
SYSTEM_START = 2048  # the FAT partition of system.img
LOADED = "Drivers: EXT2.SYS"


def boot(system, name):
    # The boot messages and DRIVES, then the root of the ext2
    # volume if it got a letter
    sock = os.path.join(OUT, f"{name}.sock")
    serial = os.path.join(OUT, f"{name}-serial.sock")
    for path in (sock, serial):
        if os.path.exists(path):
            os.remove(path)
    args = h.qemu_args(sock, system=system) + ["-serial", f"unix:{serial},server=on,wait=off"]
    proc = subprocess.Popen(args, cwd=h.ROOT, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        con = h.Console(serial, os.path.join(OUT, f"{name}-serial.txt"))
        if not con.wait_prompt(0, 180 * h.SLOW):
            return con.text(), "", ""
        drives, _ = con.run("DRIVES")
        m = re.search(r"^\s*([A-Z]):\s.*\bext2\b", drives, re.M)
        listing = con.run(f"DIR {m.group(1)}:\\")[0] if m else ""
        return con.text(), drives, listing
    finally:
        if proc.poll() is None:
            proc.kill()
        proc.wait()
        for path in (sock, serial):
            if os.path.exists(path):
                os.remove(path)


def main():
    h.require(h.SYSTEM_IMG, h.DATA_IMG, h.FLOPPY_IMG)
    shutil.rmtree(OUT, ignore_errors=True)
    os.makedirs(OUT)
    results = []

    def result(name, passed, expect, detail):
        results.append((name, passed, expect, detail, []))
        print(f"{'PASS' if passed else 'FAIL'}  {name}" + ("" if passed else f": {detail}"), flush=True)

    text, drives, listing = boot(h.SYSTEM_IMG, "driver")
    letter = re.search(r"^\s*([A-Z]):\s.*\bext2\b", drives, re.M)
    result("loaded", LOADED in text, f"startup prints `{LOADED}`", "" if LOADED in text else "no such line")
    result("mounted", letter is not None, "DRIVES: the ext2 volume with a letter", drives.strip()[-300:])
    result("readable", letter is not None and not re.search(r"not ready|invalid|error", listing, re.I),
           "DIR of its root works", listing.strip()[-200:])

    copy = os.path.join(OUT, "noext2.img")
    shutil.copyfile(h.SYSTEM_IMG, copy)
    h.run("mdel", "-i", f"{copy}@@{SYSTEM_START * h.SECTOR}", "::/SYSTEM/DRIVERS/EXT2.SYS")
    text, drives, _ = boot(copy, "nodriver")
    os.remove(copy)
    listed = re.search(r"^\s*--\s.*\bext2\b.*\(not readable\)", drives, re.M)
    result("not-loaded", LOADED not in text, "no EXT2.SYS: nothing loads", "")
    result("unreadable", listed is not None, "DRIVES: the ext2 volume listed, no letter, (not readable)",
           drives.strip()[-300:])
    result("started", "DRIVES" in text and drives != "", "ZDOS starts without it", "")

    h.write_results(os.path.join(OUT, "RESULTS.md"), "File system drivers (bios-x86)", results)
    sys.exit(1 if h.summary(results) else 0)


if __name__ == "__main__":
    main()
