#!/usr/bin/env python3
# A virtual USB keyboard that fails while in use, not pulled out: it
# resets itself (errors until configured again), or its endpoint stalls
# (until CLEAR_FEATURE). It types a word before and after each time.
#   kbd-tests.py   metal x86_64; any metal edition (tests/common.py)
# Results: build/kbd-tests-<edition>/console.txt
import os
import re
import shutil
import struct
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.join(HERE, ".."), HERE]
import common as h  # noqa: E402
import usbpad  # noqa: E402

OUT = h.suite_dir("kbd-tests")
OK, IO_ERROR, STALL = 0, 3, 4


class UsbKeyboard(usbpad.UsbPad):
    def __init__(self, path):
        self.status = OK
        self.packets = 0
        self.failed = 0
        super().__init__(path)

    def ids(self):
        return 0x1234, 0x5D03

    def answer(self, kind, body, ident):
        if kind == usbpad.SET_CONFIG and self.status == IO_ERROR and self.failed:
            self.status = OK
        super().answer(kind, body, ident)

    def control(self, kind, request, value):
        if kind == 0x02 and request == 1 and self.status == STALL:
            self.status = OK
            return b""
        if kind == 0x21:  # SET_PROTOCOL, SET_IDLE, the lights
            return b""
        if kind == 0x80 and request == 6 and value >> 8 == 2:
            body = bytes([9, 4, 0, 0, 1, 3, 1, 1, 0, 9, 0x21, 0x11, 1, 0, 1, 0x22, 63, 0, 7, 5, usbpad.IN, 3, 8, 0, 8])
            return bytes([9, 2, 9 + len(body), 0, 1, 1, 0, 0x80, 50]) + body
        return super().control(kind, request, value)

    def report_now(self, data):
        self.send(usbpad.INTERRUPT, struct.pack("<BBH", usbpad.IN, self.status, len(data)) + data, self.packets)
        self.packets += 1

    # Only errors come by themselves; keys come from type()
    def play(self):
        while not self.closed:
            if self.on and self.status != OK:
                self.failed += 1
                self.report_now(b"")
            time.sleep(0.008)

    def type(self, text):
        for c in text:
            self.report_now(bytes([0, 0, 0x28 if c == "\n" else ord(c) - 93, 0, 0, 0, 0, 0]))
            time.sleep(0.03)
            self.report_now(bytes(8))
            time.sleep(0.03)

    def fail(self, status, seconds=8):
        self.failed = 0
        self.status = status
        end = time.time() + seconds * h.SLOW
        while self.status != OK and time.time() < end:
            time.sleep(0.05)
        time.sleep(1)
        back = self.status == OK
        self.status = OK
        return back


def main():
    h.require_system()
    shutil.rmtree(OUT, ignore_errors=True)
    os.makedirs(OUT)
    sock, kbd_sock, console = (os.path.join(OUT, n) for n in ("mon.sock", "kbd.sock", "console.txt"))
    args = h.machine_args(sock, None, OUT) + ["-serial", f"file:{console}"] + usbpad.args(kbd_sock)
    if not any("xhci" in x for x in args):
        args += ["-device", "qemu-xhci"]
    proc = subprocess.Popen(args, cwd=h.ROOT, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    results = []
    try:
        mon = h.Monitor(sock)
        kbd = UsbKeyboard(kbd_sock)
        end = time.time() + h.BOOT_WAIT
        while time.time() < end and not ("C:\\>" in read(console) and kbd.on):
            time.sleep(0.2)
        time.sleep(1)
        kbd.type("wordone\n")
        for status, word in ((IO_ERROR, "wordtwo"), (STALL, "wordthree")):
            results.append((f"{'reset' if status == IO_ERROR else 'stall'}: taken up again", kbd.fail(status)))
            kbd.type(word + "\n")
            time.sleep(0.5)
        time.sleep(0.5)
        text = read(console)
        # each letter comes with cursor codes:
        letters = "".join(c for c in re.sub(r"\x1b\[[0-9;]*[A-Za-z]", "", text) if c.isalpha()).lower()
        results += [(f"typed {w}", w in letters) for w in ("wordone", "wordtwo", "wordthree")]
        kbd.close()
        mon.cmd("quit")
    finally:
        time.sleep(0.5)
        if proc.poll() is None:
            proc.kill()
        proc.wait()
    for name, right in results:
        print(("ok      " if right else "FAILED  ") + name)
    sys.exit(0 if results and all(r for _, r in results) else 1)


def read(path):
    try:
        with open(path, errors="replace") as f:
            return f.read()
    except OSError:
        return ""


if __name__ == "__main__":
    main()
