#!/usr/bin/env python3
# COM ports: COMZIG (ZDOS's API), COMPOSIX (termios on /dev/ttyS1) and
# COMWIN (Win32's comm calls) talk over COM2 to this script on the
# port's other end (QEMU's second serial port, a socket here). Each
# sends PING, gets PONG back, then checks a read that returns at once
# and that a port opens only once; COM1 stays the serial console.
# Metal: the three again over QEMU's USB serial adapter (an FTDI
# FT232), the COM port the console names (COM3 on x86; COMPOSIX:
# /dev/ttyUSB0); on ARM64 and RISC-V only that, as QEMU gives their
# machines one serial port.
#   com-tests.py              metal x86_64 (tests/common.py)
#   ZDOS_EDITION=bios ZDOS_ARCH=x86 python3 tests/serial/com-tests.py
# Needs the edition built (zig build x86_64, zig build x86) and the SDK.
# Results: build/com-tests-<edition>/RESULTS.md.
import os
import re
import shutil
import socket
import subprocess
import sys
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
import common as h  # noqa: E402

h.only("metal-x86_64", "bios-x86", "metal-arm64", "metal-riscv64")

OUT = h.suite_dir("com-tests")
DISK = os.path.join(OUT, "test.img")
MIB = 2048
PART_START, PART_SECTORS = 2048, 32 * MIB
PROGRAMS = [("zig", "COMZIG"), ("posix", "COMPOSIX"), ("win", "COMWIN")]
TARGETS = {"x86": ["-target", "x86-freestanding", "-mcpu=i686"], "x86_64": ["-target", "x86_64-freestanding", "-mno-red-zone"],
           "arm64": ["-target", "aarch64-freestanding"], "riscv64": ["-target", "riscv64-freestanding"]}
PC = h.ARCH in ("x86", "x86_64")  # COM2 a 16550 there


def build():
    # The three test programs, for the edition's CPU
    arch = "x86" if h.EDITION == "bios" else h.ARCH
    target = TARGETS[arch]
    elf = os.path.join(OUT, "comzig.elf")
    h.run("zig", "build-exe", *target, "-O", "ReleaseSmall", "-fPIE", "-fno-unwind-tables", "-fentry=zdos_entry",
          "-T", os.path.join(h.ROOT, f"sdk/linkers/app-{arch}.ld"), f"-femit-bin={elf}",
          "--dep", "zdos", "--dep", "abi", f"-Mroot={os.path.join(HERE, 'comzig.zig')}",
          "--dep", "abi", f"-Mzdos={os.path.join(h.ROOT, 'apps/zdos/zdos.zig')}",
          f"-Mabi={os.path.join(h.ROOT, 'src/kernel/abi.zig')}")
    h.run("zig", "objcopy", "-O", "binary", elf, os.path.join(OUT, "COMZIG.APP"))
    cc = os.path.join(h.ROOT, "sdk/bin/zdos-cc")
    h.run(cc, f"--arch={arch}", os.path.join(HERE, "composix.c"), "-o", os.path.join(OUT, "COMPOSIX.APP"))
    h.run(cc, f"--arch={arch}", "--win32", f"-I{os.path.join(h.ROOT, 'sdk/src')}", os.path.join(HERE, "comwin.c"),
          "-o", os.path.join(OUT, "COMWIN.APP"))


def make_disk():
    part = os.path.join(OUT, "com.part")
    h.mkfs(part, "32", PART_SECTORS // 2, "ZCOMTEST")
    for _, name in PROGRAMS:
        h.run("mcopy", "-o", "-i", part, os.path.join(OUT, name + ".APP"), f"::/{name}.APP")
    h.gpt_from_parts(DISK, PART_START + PART_SECTORS + MIB, [(part, PART_START, PART_SECTORS, h.TYPE_BASIC)])
    os.remove(part)


class Other:
    # COM2's other end: PING x answered PONG x, DONE lines kept
    def __init__(self, path):
        self.done = {}
        self.lines = []
        self.s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        for _ in range(100):
            try:
                self.s.connect(path)
                break
            except OSError:
                time.sleep(0.2)
        threading.Thread(target=self.serve, daemon=True).start()

    def serve(self):
        buf = b""
        while True:
            try:
                data = self.s.recv(4096)
            except OSError:
                return
            if not data:
                return
            buf += data
            while b"\n" in buf:
                raw, buf = buf.split(b"\n", 1)
                line = raw.decode(errors="replace").strip()
                self.lines.append(line)
                if line.startswith("PING "):
                    self.s.sendall(f"PONG {line[5:]}\r\n".encode())
                elif line.startswith("DONE "):
                    parts = line.split(" ", 3)
                    if len(parts) >= 3:
                        self.done[parts[1]] = " ".join(parts[2:])


def main():
    h.require_system()
    shutil.rmtree(OUT, ignore_errors=True)
    os.makedirs(OUT)
    build()
    make_disk()
    sock = os.path.join(OUT, "mon.sock")
    com2 = os.path.join(OUT, "com2.sock")
    console = os.path.join(OUT, "console.txt")
    usb = os.path.join(OUT, "usb.sock")
    metal = h.EDITION == "metal"
    args = h.machine_args(sock, DISK, OUT) + ["-serial", f"file:{console}"]
    if PC:
        args += ["-serial", f"unix:{com2},server=on,wait=off"]
    if metal:
        args += ["-chardev", f"socket,id=usbcom,path={usb},server=on,wait=off",
                 "-device", "usb-serial,chardev=usbcom,always-plugged=on"]
    proc = subprocess.Popen(args, cwd=h.ROOT, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    results = []
    runs = [(tag, name, "", "COM2") for tag, name in PROGRAMS] if PC else []
    usb_com = "COM3"
    try:
        mon = h.Monitor(sock)
        others = {"COM2": Other(com2)} if PC else {}
        if metal:
            others["USB"] = Other(usb)
        time.sleep(h.BOOT_WAIT)
        # the adapter's COM port, as the console names it:
        if metal:
            with open(console, errors="replace") as f:
                m = re.search(r"USB: (COM\d)", f.read())
            usb_com = m.group(1) if m else usb_com
            names = {"COMZIG": usb_com, "COMPOSIX": "/dev/ttyUSB0", "COMWIN": usb_com}
            runs += [(tag, name, names[name], "USB") for tag, name in PROGRAMS]
        for tag, name, arg, where in runs:
            other = others[where]
            for ch in f"{h.TEST_LETTER}:\\{name}" + (f" {arg}" if arg else ""):
                mon.cmd("sendkey " + h.key_name(ch))
            mon.cmd("sendkey ret")
            deadline = time.time() + 60 * h.SLOW
            while tag not in other.done and time.time() < deadline:
                time.sleep(1)
            got = other.done.get(tag, "no DONE line (timeout)")
            results.append((f"{name} {where}", got == "PASS", got))
            time.sleep(2)
        h.shot(mon, OUT, "screen")
        mon.cmd("quit")
    finally:
        time.sleep(2)
        if proc.poll() is None:
            proc.kill()
        proc.wait()
    for where, other in others.items():
        with open(os.path.join(OUT, where.lower() + ".txt"), "w") as f:
            f.write("\n".join(other.lines) + "\n")
    if metal:
        # the console's line for the adapter:
        with open(console, errors="replace") as f:
            said = re.search(r"USB: COM\d", f.read()) is not None
        results.append((f"USB: {usb_com} on the console", said, "PASS" if said else "no such line"))
    passed = sum(1 for r in results if r[1])
    with open(os.path.join(OUT, "RESULTS.md"), "w") as f:
        f.write(f"# COM ports: {h.NAME}\n\n{passed} of {len(results)} passed\n\n")
        for name, ok, detail in results:
            f.write(f"- {'PASS' if ok else 'FAIL'} {name}: {detail}\n")
    print(f"{h.NAME}: {passed} of {len(results)} passed")
    for name, ok, detail in results:
        print(f"  {'PASS' if ok else 'FAIL'} {name}: {detail}")
    sys.exit(0 if passed == len(results) else 1)


if __name__ == "__main__":
    main()
