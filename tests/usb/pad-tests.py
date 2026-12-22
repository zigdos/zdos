#!/usr/bin/env python3
# Virtual HID and Xbox gamepads through WINMM, DINPUT, XINPUT, and SDL:
# held in one position, released, then pulled out and plugged in again.
#   pad-tests.py   metal x86_64; any metal edition (tests/common.py)
# Needs the edition built and the SDK; the SDL part needs the
# ports/graphics/SDL and sdl12 ports.
# Results: build/pad-tests-<edition>/<pad>.txt
import os
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.join(HERE, ".."), HERE]
import common as h  # noqa: E402
import usbpad  # noqa: E402

OUT = h.suite_dir("pad-tests")
HELD = {"x": 1, "y": -1, "hat": 2, "buttons": 0b101}
# Expected lines for HELD: X right, Y up, hat right, buttons 1 and 3;
# HID axes rest at 128 of 255.
HID = """WINMM Test gamepad axes 4 caps 33 buttons 12
WINMM at 65535 0 32895 32895 32767 32767 pov 9000 pressed 5
XINPUT none
DINPUT device Test gamepad type 10215
DINPUT axes 4 buttons 12 povs 1
DINPUT result 0 at 1000 -1000 3 0 0 3 pov 9000 pressed 0 2
DINPUT second 0 at 1000 -1000 pov 9000
DINPUT events 1 then 8007001e, again 80040209""".splitlines()
XBOX = """WINMM Test gamepad axes 5 caps 37 buttons 10
WINMM at 65535 0 32767 32767 32767 32767 pov 9000 pressed 5
XINPUT buttons 5008 triggers 0 0 at 32767 32767 0 0
XINPUT caps 0 second user 1167
XINPUT keys 5800 5802 5813 5825
DINPUT device Test gamepad type 10215
DINPUT axes 5 buttons 10 povs 1
DINPUT result 0 at 1000 -1000 0 0 0 0 pov 9000 pressed 0 2
DINPUT second 0 at 1000 -1000 pov 9000
DINPUT events 1 then 8007001e, again 80040209""".splitlines()
SDL_HID = "Test gamepad axes 4 buttons 12 hats 1 at 32767 -32767 128 128 hat 2 pressed 0 2"
SDL_XBOX = "Test gamepad axes 6 buttons 11 hats 1 at 32767 -32767 -32767 0 0 -32767 hat 2 pressed 0 2"


def build(files):
    cc = [os.path.join(h.ROOT, "sdk/bin/zdos-cc"), f"--arch={h.ARCH}"]
    port = os.path.join(h.ROOT, "build/sdk-ports")
    jobs = [("PADTEST", "padtest.c", ["--win32", "-ldinput", "-lxinput"])]
    if os.path.exists(f"{port}/lib/{h.ARCH}/libSDL2-static.a"):
        jobs.append(("PADSDL", "padsdl.c", [f"-I{port}/include/SDL2", "-lSDL2-static"]))
    if os.path.exists(f"{port}/lib/{h.ARCH}/libSDL.a"):
        jobs.append(("PADSDL12", "padsdl.c", ["-DSDL12", f"-I{port}/include/SDL", "-lSDL"]))
    for name, src, more in jobs:
        subprocess.run([*cc, f"-I{h.ROOT}/sdk/src", os.path.join(HERE, src), *more, "-o", f"{files}/{name}.APP"], check=True)
    return [name for name, _, _ in jobs]


def wait(console, text, seconds=40):
    end = time.time() + seconds * h.SLOW
    while time.time() < end:
        with open(console, errors="replace") as f:
            if text in f.read():
                return True
        time.sleep(0.2)
    return False


def run(kind, disk, programs):
    sock, pad_sock = os.path.join(OUT, "mon.sock"), os.path.join(OUT, "pad.sock")
    console = os.path.join(OUT, kind + ".txt")
    args = h.machine_args(sock, disk, OUT) + ["-serial", f"file:{console}"] + usbpad.args(pad_sock)
    if not any("xhci" in x for x in args):
        args += ["-device", "qemu-xhci"]
    proc = subprocess.Popen(args, cwd=h.ROOT, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        mon = h.Monitor(sock)
        pad = usbpad.UsbPad(pad_sock, kind == "xbox")
        time.sleep(h.BOOT_WAIT)
        for name in programs:
            pad.set(**HELD)
            time.sleep(1)
            for ch in f"{h.TEST_LETTER}:\\{name}":
                mon.cmd("sendkey " + h.key_name(ch))
            mon.cmd("sendkey ret")
            done = {"PADTEST": "PADTEST DONE", "PADSDL": "SDL2 DONE", "PADSDL12": "SDL12 DONE"}[name]
            ready = {"PADTEST": "DINPUT second", "PADSDL": "SDL2 ready", "PADSDL12": "SDL12 ready"}[name]
            wait(console, ready)
            time.sleep(1)
            # SDL 2 takes a stick held since startup as centered; move it:
            pad.set(x=-1)
            time.sleep(0.5)
            pad.set()
            time.sleep(1)
            if name != "PADSDL12":
                pad.close()
                time.sleep(2)
                pad = usbpad.UsbPad(pad_sock, kind == "xbox")
            wait(console, done)
            time.sleep(1)
        mon.cmd("quit")
    finally:
        time.sleep(1)
        if proc.poll() is None:
            proc.kill()
        proc.wait()
    with open(console, errors="replace") as f:
        return [ln.strip() for ln in f.read().splitlines()]


def main():
    h.require_system()
    shutil.rmtree(OUT, ignore_errors=True)
    files = os.path.join(OUT, "files")
    os.makedirs(files)
    programs = build(files)
    disk = os.path.join(OUT, "test.img")
    with open(disk, "wb") as f:
        f.truncate(128 << 20)
    h.mfsdir(disk, 262144, files)
    bad = 0
    for kind, want, sdl in (("hid", HID, SDL_HID), ("xbox", XBOX, SDL_XBOX)):
        want = list(want)
        if "PADSDL" in programs:
            want += ["SDL2 " + sdl, "SDL2 centered 1 released 1 pulled out 1 plugged in 1"]
            want += ["SDL2 controller a 1 dpad right 1 left x 32767 right trigger 0"] if kind == "xbox" else []
        if "PADSDL12" in programs:
            want += ["SDL12 " + sdl, "SDL12 centered 1 released 1"]
        got = run(kind, disk, programs)
        missing = [x for x in want if x not in got]
        bad += len(missing)
        print(f"{kind}: {len(want) - len(missing)} of {len(want)} lines right")
        for x in missing:
            print(f"  missing: {x}")
        if missing:
            print("  got:\n" + "\n".join("    " + x for x in got if x.startswith(("WINMM", "XINPUT", "DINPUT", "SDL", "PADTEST"))))
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
