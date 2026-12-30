#!/usr/bin/env python3
# P9.SYS: folders of the host as drives, one writable and one read
# only, on metal x86_64, ARM64, RISC-V, or BIOS (default metal
# x86_64; another: tests/common.py):
#   p9-tests.py          over virtio
#   p9-tests.py --tcp    from servers on this computer (p9srv, a
#                        project of its own: P9SRV_EXE=, else
#                        ../p9stack/build/p9srv)
# Results: build/p9-tests*/RESULTS.md.
import hashlib
import os
import re
import shutil
import signal
import socket
import subprocess
import sys
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
import common as h  # noqa: E402

h.only("metal-x86_64", "metal-arm64", "metal-riscv64", "bios-x86")

TCP = "--tcp" in sys.argv
OUT = h.suite_dir("p9-tcp-tests" if TCP else "p9-tests")
SERVER = os.environ.get("P9SRV_EXE", os.path.join(h.ROOT, "../p9stack/build/p9srv"))
KEY = "a key of the tests"
RW, RO = os.path.join(OUT, "rw"), os.path.join(OUT, "ro")
MANY = 1500  # files of one folder
LONG = "a long name " * 18 + "end"


def share(name, folder, readonly):
    return ["-fsdev", f"local,id={name},path={folder},security_model=none,readonly={readonly}",
            "-device", f"virtio-9p-pci,fsdev={name},mount_tag={name}"]


class Server:
    def __init__(self, *args):
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            self.port = s.getsockname()[1]
        self.args = [SERVER, "-l", f"127.0.0.1:{self.port}", *args]
        self.start()

    def start(self):
        self.proc = subprocess.Popen(self.args, stderr=subprocess.DEVNULL)

    def stop(self):
        self.proc.kill()
        self.proc.wait()


def configure(con, servers):
    names = ",".join(f"10.0.2.2:{s.port}/{n}" for n, s in servers.items())
    con.run(f"ECHO {KEY} > C:\\CONF\\P9.KEY")
    con.run(f"ECHO DRIVES={names} >> C:\\CONF\\P9.CFG")
    reboot(con)


def reboot(con):
    at = len(con.text())
    con.send("REBOOT")
    if not con.wait_prompt(at, 180 * h.SLOW):
        raise SystemExit("no prompt: " + con.text()[-500:])


# DRIVES= changed while ZDOS runs
def live(con, result, servers):
    exe = os.path.join(RW, "NETDRV.APP")
    r = subprocess.run([os.path.join(h.ROOT, "sdk/bin/zdos-cc"), f"--arch={h.ARCH}", "-O2", "-o", exe,
                        os.path.join(HERE, "netdrives.c")], capture_output=True, text=True)
    if r.returncode:
        raise SystemExit("zdos-cc: " + r.stderr)
    at = {n: f"10.0.2.2:{s.port}/{n}" for n, s in servers.items()}
    con.run(f"ECHO {KEY} > C:\\CONF\\P9.KEY")

    def update(names, app="C:\\NETDRV", held=""):
        con.run(f"ECHO DRIVES={names} >> C:\\CONF\\P9.CFG")
        out, _ = con.run(f"{app} {held}")
        drives, _ = con.run("DRIVES")
        return out, dict(re.findall(r"^\s*([A-Z]):\s+(SHARED|FIXED)\s+9P\b", drives, re.M))

    # The program comes over the first drive, made by a restart:
    con.run(f"ECHO DRIVES=S={at['SHARED']} >> C:\\CONF\\P9.CFG")
    reboot(con)
    con.run("COPY S:\\NETDRV.APP C:\\NETDRV.APP")
    con.run("ECHO DRIVES= >> C:\\CONF\\P9.CFG")
    reboot(con)
    out, d = update(f"M={at['FIXED']}")
    result("live-first", d == {"M": "FIXED"} and "updated" in out, "the first drive without a restart", f"{out} {d}")
    out, d = update(f"M={at['FIXED']},{at['SHARED']},Q={at['SHARED']}", held="M:\\LINES.TXT")
    other = [x for x in d if x not in "MQ"]
    result("live-add", len(d) == 3 and d.get("Q") == "SHARED" and len(other) == 1 and "still open" in out,
           "two more; open files go on", f"{out} {d}")
    con.send("M:")
    time.sleep(1)
    out, d = update(f"Q={at['SHARED']}", held="M:\\LINES.TXT")
    result("live-remove", d == {"Q": "SHARED"} and "closed" in out, "two gone, a file open on one fails", f"{out} {d}")
    out, _ = con.run("DIR")
    result("live-current", "NETDRV" in out.upper(), "the current drive gone: on C:", out)
    out, d = update(f"R={at['SHARED']},Q={at['FIXED']}")
    text, _ = con.run("DIR Q:\\")
    result("live-letters", d == {"R": "SHARED", "Q": "FIXED"} and "LINES" in text, "letters moved between servers", f"{out} {d}")
    for i in range(20):
        out, d = update(f"Z={at['SHARED' if i % 2 else 'FIXED']}")
    result("live-many", d == {"Z": "SHARED"}, "20 changes", f"{out} {d}")
    def drive():
        return con.run("DRIVES")[0]

    shared = servers["SHARED"]
    shared.stop()
    gone, _ = con.run("DIR Z:\\")
    result("away", "(not connected)" in drive() and "NETDRV" not in gone, "DRIVES: not connected", gone)
    shared.start()
    time.sleep(2.5)
    back, _ = con.run("DIR Z:\\")
    result("back", "(not connected)" not in drive() and "NETDRV" in back, "used again: connected", back)
    out, d = update("")
    result("live-none", d == {}, "none left", f"{out} {d}")
    con.run("DEL C:\\NETDRV.APP")
    for f in os.listdir(RW):
        if f.startswith("NETDRV"):
            os.unlink(os.path.join(RW, f))


def md5(path):
    return hashlib.md5(open(path, "rb").read()).hexdigest()


def make():
    shutil.rmtree(OUT, ignore_errors=True)
    os.makedirs(os.path.join(RW, "Deep/er/and/deeper"))
    os.makedirs(os.path.join(RO, "many"))
    with open(os.path.join(RO, "BIG.BIN"), "wb") as f:
        f.write(os.urandom(40 * 1024 * 1024 + 4321))
    for i in range(MANY):
        open(os.path.join(RO, f"many/file{i:04}.txt"), "w").write(f"{i}\n")
    with open(os.path.join(RO, "LINES.TXT"), "w") as f:
        f.writelines(f"line {i}\n" for i in range(200000))
    open(os.path.join(RO, "empty"), "w").close()
    open(os.path.join(RO, LONG), "w").write("long\n")
    open(os.path.join(RW, "Deep/er/and/deeper/x.txt"), "w").write("deep\n")


# The server restarted, stopped, and silent
def away(con, sh, same, result, servers, w, r):
    big = servers["FIXED"]
    big.stop()
    big.start()
    same("restart", f"cat {r}:/many/file0007.txt", "7", "found again after a restart")
    same("mkdir-after", f"mkdir {w}:/again; ls {w}:/", "again", "a folder made")
    os.rmdir(os.path.join(RW, "again"))
    copy = os.path.join(RW, "COPY.BIN")
    cuts = []

    def cut():
        for s in list(servers.values()) * 3:
            time.sleep(0.25)
            s.stop()
            cuts.append(os.path.getsize(copy) if os.path.exists(copy) else 0)
            time.sleep(0.2)
            s.start()

    t = threading.Thread(target=cut)
    t.start()
    out, _ = con.run(f"COPY {r}:\\BIG.BIN {w}:\\COPY.BIN")
    t.join()
    whole = os.path.getsize(os.path.join(RO, "BIG.BIN"))
    result("cut", os.path.exists(copy) and md5(copy) == md5(os.path.join(RO, "BIG.BIN"))
           and sum(0 < n < whole for n in cuts) > 1, "a copy goes on after restarts of both servers", f"{cuts} {out}")
    big.stop()
    out, rc = sh(f"cat {r}:/many/file0008.txt")
    result("stopped", rc != 0, "an error without its server", out)
    big.start()
    same("back", f"sleep 3; cat {r}:/many/file0008.txt", "8", "and there again")
    big.proc.send_signal(signal.SIGSTOP)
    start = time.time()
    con.run(f'ash -c "cat {r}:/many/file0009.txt" &')
    out, rc = sh("ls C:/APPS | wc -l; echo free")
    took = time.time() - start
    result("silent", "free" in out and took < 4, "C: goes on while a server is silent", f"{took:.1f} s: {out}")
    big.proc.send_signal(signal.SIGCONT)
    same("answers", f"sleep 6; cat {r}:/many/file0010.txt", "10", "and it answers again")


def main():
    h.require_system()
    make()
    results = []

    def result(name, passed, expect, detail=""):
        results.append((name, passed, expect, detail, []))
        print(f"{'PASS' if passed else 'FAIL'}  {name}" + ("" if passed else f": {detail[-300:]}"), flush=True)

    sock, serial = os.path.join(OUT, "mon.sock"), os.path.join(OUT, "serial.sock")
    args = h.qemu_args(sock) + ["-serial", f"unix:{serial},server=on,wait=off"]
    servers = {}
    if TCP:
        h.require(SERVER, hint="build p9srv first: zig build native")
        with open(os.path.join(OUT, "key"), "w") as f:
            f.write(KEY)
        servers = {"SHARED": Server("-w", "-k", os.path.join(OUT, "key"), "SHARED=" + RW),
                   "FIXED": Server("FIXED=" + RO)}
        args[args.index("-net"):args.index("-net") + 2] = ["-netdev", "user,id=n0", "-device", "e1000e,netdev=n0"]
    else:
        args += share("SHARED", RW, "off") + share("FIXED", RO, "on")
    proc = subprocess.Popen(args, cwd=h.ROOT, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        con = h.Console(serial, os.path.join(OUT, "serial.txt"))
        if not con.wait_prompt(0, 180 * h.SLOW):
            raise SystemExit("no prompt: " + con.text()[-500:])
        if TCP:
            live(con, result, servers)
            configure(con, servers)
        drives, _ = con.run("DRIVES")
        found = {n: m.group(1) for n in ("SHARED", "FIXED")
                 if (m := re.search(rf"^\s*([A-Z]):\s+{n}\s+9P\b", drives, re.M))}
        result("drives", len(found) == 2, "DRIVES: both by label, 9P", drives)
        if len(found) != 2:
            raise SystemExit(1)
        w, r = found["SHARED"], found["FIXED"]

        def sh(line, timeout=h.CONSOLE_WAIT):
            return con.run(f'ash -c "{line}"', timeout=timeout)

        def same(name, line, want, expect):
            out, rc = sh(line)
            result(name, want in out.split("\n", 1)[-1] and rc == 0, expect, out)

        same("lines", f"tail -n 1 {r}:/LINES.TXT", "line 199999", "a text file read to its end")
        same("list", f"ls {r}:/many | wc -l", str(MANY), f"{MANY} files in one folder")
        same("names", f"ls {r}:/", LONG, "a name of over 200 letters")
        same("empty", f"wc -c {r}:/empty", "0 ", "an empty file")
        same("deep", f"cat {w}:/Deep/er/and/deeper/x.txt", "deep", "a path of folders")
        out, rc = sh(f"cat {r}:/many/none")
        result("missing", rc != 0, "a missing file fails", out)
        out, rc = sh(f"cat {r}:/MANY/file0001.txt")
        result("case", rc != 0, "letter case counts", out)
        for name, line in (("ro-write", f"echo x > {r}:/new"), ("ro-delete", f"rm {r}:/empty"),
                           ("ro-mkdir", f"mkdir {r}:/dir")):
            out, rc = sh(line)
            result(name, rc != 0, "refused on the read-only drive", out)

        out, _ = con.run(f"COPY {r}:\\BIG.BIN {w}:\\COPY.BIN")
        copy = os.path.join(RW, "COPY.BIN")
        result("write", os.path.exists(copy) and md5(copy) == md5(os.path.join(RO, "BIG.BIN")),
               "40 MB copied, equal on the host", out)
        sh(f"echo one > {w}:/a.txt; echo two >> {w}:/a.txt")
        a = os.path.join(RW, "a.txt")
        result("append", os.path.exists(a) and open(a).read() == "one\ntwo\n", "written, then appended")
        sh(f"mkdir {w}:/new; mv {w}:/a.txt {w}:/new/b.txt")
        result("rename", os.path.exists(os.path.join(RW, "new/b.txt")) and not os.path.exists(a), "moved to a new folder")
        same("rewrite", f"echo long line > {w}:/c; cat {w}:/c; echo s > {w}:/c; wc -c {w}:/c", "2 ", "a file emptied and rewritten")
        out, rc = sh(f"rmdir {w}:/new")
        result("not-empty", rc != 0, "a full folder stays", out)
        sh(f"rm -r {w}:/new {w}:/COPY.BIN {w}:/c")
        result("delete", os.listdir(RW) == ["Deep"], "files and folders deleted", str(os.listdir(RW)))
        open(os.path.join(RW, "host.txt"), "w").write("first")
        same("host", f"cat {w}:/host.txt; echo", "first", "a file the host made")
        open(os.path.join(RW, "host.txt"), "w").write("second")
        same("changed", f"sleep 1; cat {w}:/host.txt; echo", "second", "and changed")
        start = time.time()
        out, rc = sh(f"cat {r}:/BIG.BIN > /dev/null")
        print(f"read: {40 / (time.time() - start):.0f} MB/s")
        if TCP:
            away(con, sh, same, result, servers, w, r)
    finally:
        if proc.poll() is None:
            proc.kill()
        proc.wait()
        for s in servers.values():
            s.stop()
    h.write_results(os.path.join(OUT, "RESULTS.md"), f"Folders of the host ({h.NAME})", results)
    sys.exit(1 if h.summary(results) else 0)


if __name__ == "__main__":
    main()
