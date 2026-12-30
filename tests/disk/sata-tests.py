#!/usr/bin/env python3
# The SATA driver on the BIOS edition: mbr.img on an AHCI controller.
# ZDOS takes the port over from the firmware, and a file copied to its
# ext2 volume is right there and on the image later.
#   sata-tests.py
# Needs the BIOS edition and its data disk: zig build x86 test-disks.
# Results: build/sata-tests/RESULTS.md.
import filecmp
import os
import re
import shutil
import socket
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
import common as h  # noqa: E402

h.only("bios-x86")

OUT = h.suite_dir("sata-tests")
PART_START = 2048  # the FAT partition of system.img, the ext2 one of mbr.img
SOURCE = "SYSTEM/ZWIN.APP"  # longer than one command moves
MEMORY = 256 << 20  # qemu_args' -m


def ask(sock, command):
    # A monitor command's answer:
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as mon:
        mon.settimeout(10)
        mon.connect(sock)
        text = b""
        for line in (None, command):
            if line:
                mon.sendall(line.encode() + b"\n")
                text = b""
            while not text.endswith(b"(qemu) "):
                data = mon.recv(65536)
                if not data:
                    break
                text += data
    return h.ANSI.sub("", text.decode(errors="replace")).replace("\r", "")


def command_list(sock):
    # Where port 0 has its commands (PxCLB):
    bar = re.search(r"SATA controller.*?BAR5: 32 bit memory at (0x[0-9a-f]+)", ask(sock, "info pci"), re.S)
    word = bar and re.search(r"^[0-9a-f]+: (0x[0-9a-f]+)", ask(sock, f"xp /1wx {int(bar[1], 16) + 0x100:#x}"), re.M)
    return int(word[1], 16) if word else 0


def main():
    h.require(h.SYSTEM_IMG, h.DATA_IMG, h.FLOPPY_IMG)
    shutil.rmtree(OUT, ignore_errors=True)
    os.makedirs(OUT)
    results = []

    def result(name, passed, expect, detail):
        results.append((name, passed, expect, detail, []))
        print(f"{'PASS' if passed else 'FAIL'}  {name}" + ("" if passed else f": {detail}"), flush=True)

    disk, sock, serial = (os.path.join(OUT, n) for n in ("disk.img", "mon.sock", "serial.sock"))
    shutil.copyfile(h.DATA_IMG, disk)
    args = h.qemu_args(sock, data=None) + [
        "-device", "ich9-ahci,id=ahci",
        "-drive", f"file={disk},if=none,id=sata0,format=raw", "-device", "ide-hd,drive=sata0,bus=ahci.0",
        "-serial", f"unix:{serial},server=on,wait=off",
    ]
    proc = subprocess.Popen(args, cwd=h.ROOT, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    drives, copied, compared, at = "", None, None, 0
    try:
        con = h.Console(serial, os.path.join(OUT, "serial.txt"))
        if con.wait_prompt(0, 60 * h.SLOW):
            drives, _ = con.run("DRIVES")
            at = command_list(sock)
            source = "C:\\" + SOURCE.replace("/", "\\")
            copied = con.run(f"COPY {source} D:\\COPY.BIN")
            compared = con.run(f"COMP {source} D:\\COPY.BIN")
            ask(sock, "stop")
    finally:
        proc.kill()
        proc.wait()

    result("drive", bool(re.search(r"^\s*D:\s.*\bext2\b", drives, re.M)), "DRIVES: the ext2 volume as D:", drives[-300:])
    # The firmware's own list is in the last MiB, which it reserves:
    result("driver", 0 < at < MEMORY - (1 << 20), "the port's commands are in ZDOS's memory", f"{at:#x}")
    result("copy", copied is not None and copied[1] == 0, "COPY to D: works", str(copied))
    result("compare", compared is not None and compared[1] == 0, "COMP: the same", str(compared))

    want, got, part = (os.path.join(OUT, n) for n in ("want.bin", "got.bin", "ext2.part"))
    h.run("mcopy", "-n", "-i", f"{h.SYSTEM_IMG}@@{PART_START * h.SECTOR}", f"::/{SOURCE}", want)
    offset = PART_START * h.SECTOR
    subprocess.run(["debugfs", "-R", f"dump /COPY.BIN {got}", f"{disk}?offset={offset}"], stderr=subprocess.DEVNULL)
    same = os.path.exists(got) and filecmp.cmp(want, got, shallow=False)
    result("image", same, "the same file on the image", "missing or different")
    with open(disk, "rb") as src, open(part, "wb") as dst:
        src.seek(offset)
        dst.write(src.read(64 << 20))
    check = subprocess.run(["e2fsck", "-fn", part], capture_output=True, text=True)
    result("volume", check.returncode == 0, "e2fsck finds nothing", check.stdout[-300:])

    for path in (disk, part, want, got, sock, serial):
        if os.path.exists(path):
            os.remove(path)
    h.write_results(os.path.join(OUT, "RESULTS.md"), "SATA disks (bios-x86)", results)
    sys.exit(1 if h.summary(results) else 0)


if __name__ == "__main__":
    main()
