#!/usr/bin/env python3
# Go on ZDOS (ports/coding/golang, its build.sh first, then the image):
# osnet (the standard library: files, programs, signals, TCP, UDP, DNS,
# HTTP, TLS), modrun (popular modules, in two programs: one would pass
# the 64 MB a program may have), and hello built by the Go in ZDOS.
# The programs are built here and given on a FAT disk D:; one VM with
# the network.
#   go-tests.py [EDITION]   default from ZDOS_EDITION / ZDOS_ARCH
#   (tests/common.py), metal x86_64:
#   ZDOS_EDITION=metal ZDOS_ARCH=arm64 python3 tests/ports/go-tests.py
import os
import re
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
if len(sys.argv) > 1:
    os.environ["ZDOS_EDITION"], os.environ["ZDOS_ARCH"] = sys.argv[1].split("-", 1)
sys.path.insert(0, os.path.join(HERE, ".."))
import common  # noqa: E402

SRC = os.path.join(HERE, "golang")
OUT = common.suite_dir("go-tests")
GOROOT = os.path.join(common.BUILD, "golang", "goroot")
GO = os.path.join(GOROOT, "bin", "go")
GOARCH = {"x86": "386", "x86_64": "amd64"}.get(common.ARCH, common.ARCH)
DISK_MB = 1024
HALVES = 2

ENV = dict(os.environ, GOTOOLCHAIN="local", GOOS="zdos", GOARCH=GOARCH, CGO_ENABLED="0", GOFLAGS="-mod=mod",
           GOPATH=os.path.join(common.BUILD, "golang", "gopath"))
ENV.pop("GOROOT", None)

# BIOS emulated (no KVM): common.SLOW is 1 there all the same
SLOW = common.SLOW * (3 if common.EDITION == "bios" and common.ACCEL == "tcg" else 1)

# The test disk: E: on BIOS (its data disk is D:)
L = "E" if common.EDITION == "bios" else "D"

# Each test's name (None: a step, not counted), command, time limit
# in seconds, and the lines its output must have:
RUNS = [
    ("osnet", rf"{L}:\osnet.app {L}:\ net", 600, ["failed: 0"]),
    ("osnet in the temporary folder", rf"{L}:\osnet.app", 300, ["failed: 0"]),
] + [(f"modrun {i + 1}/{HALVES}", rf"{L}:\modrun{i}.app {L}:\ ", 900, []) for i in range(HALVES)] + [
    (None, rf"SET GOCACHE={L}:\GOCACHE", 30, []),  # not on the system drive
    (None, f"{L}:", 30, []),
    (None, r"CD \HELLO", 30, []),
    ("go build", "go build -o hello.app .", 600, []),
    # (a missing hello.app: go build failed)
    ("hello", "hello.app", 60, ["hello from Go on ZDOS", "sum 14"]),
]
TESTS = [r for r in RUNS if r[0]]


def build(folder, out, src=None):
    d = os.path.join(OUT, "src", folder)
    shutil.rmtree(d, ignore_errors=True)
    shutil.copytree(os.path.join(SRC, folder), d)
    if src is not None:
        with open(os.path.join(d, "main.go"), "w") as f:
            f.write(src)
    r = subprocess.run([GO, "build", "-gcflags=-e", "-o", out, "."], cwd=d, env=ENV, text=True,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    return d, r


# modrun's tests split into halves, each half without the imports its
# tests don't use:
def modrun_halves():
    src = open(os.path.join(SRC, "modrun", "main.go")).read()
    a = src.index("}{\n\t{") + 3
    b = src.index("\n}\n\ntype quiet")
    tests = re.split(r"(?<=\n\t\}\},)\n(?=\t\{\")", src[a:b])
    for i in range(HALVES):
        s = src[:a] + "\n".join(tests[i::HALVES]) + src[b:]
        out = os.path.join(OUT, f"modrun{i}.app")
        while True:
            d, r = build("modrun", out, s)
            unused = re.findall(r"main.go:(\d+):.*imported(?: as \w+)? and not used", r.stdout)
            if not unused:
                break
            lines = s.split("\n")
            for k in sorted(map(int, unused), reverse=True):
                del lines[k - 1]
            s = "\n".join(lines)
        if "serveSFTP" not in s:
            os.remove(os.path.join(d, "ssh.go"))
            d, r = build("modrun", out, s)
        if r.returncode != 0:
            raise SystemExit(f"modrun half {i} doesn't build:\n{r.stdout[-3000:]}")


def disk():
    path = os.path.join(OUT, "godisk.img")
    with open(path, "wb") as f:
        f.truncate(DISK_MB << 20)
    subprocess.run(["mkfs.fat", "-F", "32", "-n", "GODISK", path], check=True, stdout=subprocess.DEVNULL)
    files = [os.path.join(OUT, "osnet.app")] + [os.path.join(OUT, f"modrun{i}.app") for i in range(HALVES)]
    subprocess.run(["mcopy", "-o", "-i", path, *files, "::/"], check=True)
    subprocess.run(["mcopy", "-s", "-o", "-i", path, os.path.join(SRC, "hello"), "::/HELLO"], check=True)
    return path


def main():
    if not os.path.exists(GO):
        raise SystemExit("no Go for ZDOS: ports/coding/golang/build.sh first")
    common.require_system()
    os.makedirs(OUT, exist_ok=True)
    print(f"Building the test programs for zdos/{GOARCH}")
    _, r = build("osnet", os.path.join(OUT, "osnet.app"))
    if r.returncode != 0:
        raise SystemExit(f"osnet doesn't build:\n{r.stdout[-3000:]}")
    modrun_halves()
    d = disk()

    sock, ser = os.path.join(OUT, "monitor"), os.path.join(OUT, "serial")
    for s in (sock, ser):
        if os.path.exists(s):
            os.remove(s)
    args = common.machine_args(sock, d, OUT)
    args[args.index("-m") + 1] = "1G"
    if common.EDITION == "bios":
        # a Pentium 4: Go's 386 code needs SSE2
        args[args.index("-cpu") + 1] = ("pentium3,+sse2,vendor=GenuineIntel,family=15,model=2,stepping=9,"
                                        "xlevel=0x80000004,model-id=Intel(R) Pentium(R) 4 CPU 2.80GHz")
    k = args.index("-net")
    args[k:k + 2] = ["-netdev", "user,id=n0", "-device", "e1000,netdev=n0"]
    args += ["-serial", f"unix:{ser},server,nowait"]
    vm = subprocess.Popen(args, cwd=OUT, stdout=subprocess.DEVNULL, stderr=open(os.path.join(OUT, "qemu.err"), "w"))
    results = []
    try:
        con = common.Console(ser, os.path.join(OUT, "serial.log"))
        if not con.wait_prompt(0, 180 * SLOW):
            raise SystemExit("no prompt: " + con.text()[-2000:])
        time.sleep(5)  # DHCP
        for name, cmd, limit, want in RUNS:
            start = time.time()
            out, rc = con.run(cmd, timeout=limit * SLOW)
            failed = [line for line in out.splitlines() if line.startswith(("FAIL", "STUCK"))]
            failed += [f"missing: {w}" for w in want if w not in out]
            ok = rc == 0 and not failed
            if name is None:
                if rc is None:
                    break
                continue
            results.append((name, ok))
            print(f"{'ok  ' if ok else 'FAIL'} {name} ({time.time() - start:.0f} s, exit {rc})")
            for line in failed:
                print("     " + line[:200])
            if rc is None:
                break
    finally:
        vm.kill()
        vm.wait()
    bad = [n for n, ok in results if not ok] + [r[0] for r in TESTS[len(results):]]
    print(f"{len(TESTS) - len(bad)} of {len(TESTS)} passed; serial log: {os.path.relpath(os.path.join(OUT, 'serial.log'), common.ROOT)}")
    sys.exit(1 if bad else 0)


main()
