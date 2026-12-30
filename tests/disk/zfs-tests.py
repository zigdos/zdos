#!/usr/bin/env python3
# ZFS.SYS on a copy of build/zfs.img (sudo tools/zfs/make-image.sh):
# files and folders made, changed, and deleted (zfs/gen.sh), many
# small ones (bulk.sh); a restart and what is left (chk.sh), all
# rewritten and removed (rerun.sh); zdb checks the pool after
# each boot (tools/zfs/zcheck.sh). Typed at the serial console.
#   zfs-tests.py      metal x86_64; any edition (tests/common.py)
# Results: build/zfs-tests-<edition>/RESULTS.md.
import os
import re
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
import common as h  # noqa: E402

h.only("metal-x86_64", "metal-arm64", "metal-riscv64", "bios-x86")

OUT = h.suite_dir("zfs-tests")
SOURCE = os.path.join(h.BUILD, "zfs.img")
ZFS = os.path.join(OUT, "zfs.img")
LOG = os.path.join(OUT, "zlog.img")
SCRIPTS = os.path.join(HERE, "zfs")
ZCHECK = os.path.join(h.ROOT, "tools", "zfs", "zcheck.sh")
LONG = 300 * h.SLOW  # seconds for a script


def second_disk(img):
    # The ZFS disk, beside the test disk (the log)
    if h.EDITION == "bios":
        return ["-drive", f"file={img},format=raw,if=ide,index=3"]
    device = "virtio-blk-pci,drive=zfs0" if h.ARCH in ("arm64", "riscv64") else "ide-hd,drive=zfs0,bus=ide.1"
    return ["-drive", f"file={img},if=none,id=zfs0,format=raw", "-device", device]


def make_log():
    # FAT, label ZLOG: the scripts and big.txt
    h.run("mkfs.fat", "-F", "16", "-n", "ZLOG", "-C", LOG, str(64 * 1024))
    big = os.path.join(OUT, "big.txt")
    with open(big, "w", newline="\n") as f:
        for i in range(40000):
            f.write(f"line {i:06d} of the big file, the same on every run\n")
    for name in sorted(os.listdir(SCRIPTS)) + [big]:
        path = name if os.path.isabs(name) else os.path.join(SCRIPTS, name)
        h.run("mcopy", "-o", "-i", LOG, path, "::/" + os.path.basename(path))


def boot(name, work):
    # work(con, zfs_root, log_root) while ZDOS runs, then SHUTDOWN
    sock = os.path.join(OUT, f"{name}.sock")
    serial = os.path.join(OUT, f"{name}-serial.sock")
    for path in (sock, serial):
        if os.path.exists(path):
            os.remove(path)
    args = h.machine_args(sock, LOG, OUT) + second_disk(ZFS) + ["-serial", f"unix:{serial},server=on,wait=off"]
    proc = subprocess.Popen(args, cwd=h.ROOT, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        con = h.Console(serial, os.path.join(OUT, f"{name}-serial.txt"))
        if not con.wait_prompt(0, 180 * h.SLOW):
            return {"boot": "no prompt"}
        drives, _ = con.run("DRIVES")
        z = re.search(r"^\s*([A-Z]):\s.*\bZFS\b", drives, re.M)
        log = re.search(r"^\s*([A-Z]):\s+ZLOG\b", drives, re.M)
        if not z or not log:
            return {"boot": "drives not found: " + drives.strip()[-300:]}
        out = work(con, f"/{z.group(1)}:", f"/{log.group(1)}:")
        con.send("SHUTDOWN")
        proc.wait(timeout=120)
        return out
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()
        for path in (sock, serial):
            if os.path.exists(path):
                os.remove(path)


def script(con, log, name, *args):
    out, _ = con.run(f"ash {log}/{name} {' '.join(args)}", timeout=LONG)
    return out


def in_order(text, lines):
    # The lines, in this order (others between); the first missing
    at = 0
    rows = [r.strip() for r in text.splitlines()]
    for want in lines:
        while at < len(rows) and rows[at] != want:
            at += 1
        if at == len(rows):
            return want
        at += 1
    return None


def zdb():
    # zdb on the pool: no leaks, no errors
    r = subprocess.run(["bash", ZCHECK, ZFS, "-b", "zdos"], capture_output=True, text=True)
    text = r.stdout + r.stderr
    ok = r.returncode == 0 and "No leaks" in text and not re.search(r"error|corrupt", text, re.I)
    found = [ln.strip() for ln in text.splitlines() if "leak" in ln.lower() or "error" in ln.lower()]
    return ok, " | ".join(found[-3:]) or text.strip()[-200:]


def main():
    h.require(SOURCE, hint="make it first: sudo tools/zfs/make-image.sh")
    h.require_system()
    shutil.rmtree(OUT, ignore_errors=True)
    os.makedirs(OUT)
    shutil.copyfile(SOURCE, ZFS)
    make_log()
    results = []

    def result(name, problem, expect, detail=""):
        passed = problem is None
        results.append((name, passed, expect, detail if passed else f"{problem} -- {detail}", []))
        print(f"{'PASS' if passed else 'FAIL'}  {name}" + ("" if passed else f": {problem}"), flush=True)

    def first(con, z, log):
        return {"gen": script(con, log, "gen.sh", z, log), "bulk": script(con, log, "bulk.sh", z, "50")}

    out = boot("first", first)
    if "boot" in out:
        result("boot", out["boot"], "ZDOS starts, the ZFS volume and the log have letters")
        return finish(results)
    gen = out["gen"]
    result("gen", in_order(gen, ["== create", "hello", "== append", "hello", "world", "== overwrite", "over",
                                 "== dirs", "== big", "BIGSAME", "short", "== delete", "== open", "kept", "one", "two",
                                 "gen done"]),
           "made, appended, overwritten, renamed, moved, copied, deleted", gen.strip()[-300:])
    tail = gen[gen.find("== delete"):]
    result("deleted", "hello.txt still listed" if "hello.txt" in tail else None, "hello.txt gone", tail.strip())
    result("bulk", in_order(out["bulk"], ["50", "bulk done"]), "50 small files", out["bulk"].strip()[-200:])
    ok, detail = zdb()
    result("zdb-first", None if ok else "zdb found problems", "zdb: no leaks, no errors", detail)

    def second(con, z, log):
        return {"chk": script(con, log, "chk.sh", z, log), "rerun": script(con, log, "rerun.sh", z)}

    out = boot("second", second)
    if "boot" in out:
        result("restart", out["boot"], "ZDOS starts again")
        return finish(results)
    result("kept", in_order(out["chk"], ["renamed.txt", "over", "short", "BIGSAME", "50", "8", "chk done"]),
           "after a restart: the folders, files and their contents", out["chk"].strip()[-300:])
    rerun = out["rerun"]
    result("rerun", in_order(rerun, ["9", "rerun done"]) or ("bulk still listed" if re.search(r"^bulk$", rerun, re.M)
                                                            else None),
           "50 files rewritten, the folder removed", rerun.strip()[-200:])
    ok, detail = zdb()
    result("zdb-second", None if ok else "zdb found problems", "zdb: no leaks, no errors", detail)
    finish(results)


def finish(results):
    h.write_results(os.path.join(OUT, "RESULTS.md"), f"ZFS ({h.NAME})", results)
    sys.exit(1 if h.summary(results) else 0)


if __name__ == "__main__":
    main()
