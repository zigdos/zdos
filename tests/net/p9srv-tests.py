#!/usr/bin/env python3
# P9SRV in QEMU: the client tests of p9stack (a project of its own:
# P9SRV_TESTS=, else ../p9stack/tests) from this computer, then P9.SYS
# as a client of the same ZDOS.
#   p9srv-tests.py    metal x86_64; another edition: tests/common.py
# Results: build/p9srv-tests*/RESULTS.md.
import os
import re
import shutil
import socket
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
import common as h  # noqa: E402

TESTS = os.environ.get("P9SRV_TESTS", os.path.join(h.ROOT, "../p9stack/tests"))
sys.path.insert(0, TESTS)
from client import Client, Failed  # noqa: E402

OUT = h.suite_dir("p9srv-tests")
CFG, KEY = "C:\\CONF\\P9.CFG", "C:\\CONF\\P9.KEY"


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def fails(number, f, *a, **k):
    try:
        f(*a, **k)
    except Failed as e:
        return e.number == number
    except (ConnectionError, OSError):
        return number is None
    return False


def main():
    h.require_system()
    shutil.rmtree(OUT, ignore_errors=True)
    os.makedirs(OUT)
    results = []
    port = free_port()

    def result(name, passed, expect, detail=""):
        results.append((name, bool(passed), expect, detail, []))
        print(f"{'PASS' if passed else 'FAIL'}  {name}" + ("" if passed else f": {detail[-600:]}"), flush=True)

    sock, serial = os.path.join(OUT, "mon.sock"), os.path.join(OUT, "serial.sock")
    args = h.qemu_args(sock) + ["-serial", f"unix:{serial},server=on,wait=off"]
    args[args.index("-net"):args.index("-net") + 2] = [
        "-netdev", f"user,id=n0,hostfwd=tcp:127.0.0.1:{port}-:5640", "-device", "e1000e,netdev=n0"]
    proc = subprocess.Popen(args, cwd=h.ROOT, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        con = h.Console(serial, os.path.join(OUT, "serial.txt"))
        if not con.wait_prompt(0, 180 * h.SLOW):
            raise SystemExit("no prompt: " + con.text()[-500:])

        def reboot():
            at = len(con.text())
            con.send("REBOOT")
            if not con.wait_prompt(at, 180 * h.SLOW):
                raise SystemExit("no prompt: " + con.text()[-500:])

        def until(f, seconds=20):
            end = time.time() + seconds * h.SLOW
            while time.time() < end:
                try:
                    return f()
                except (ConnectionError, OSError):
                    time.sleep(0.5)
            return None

        out, _ = con.run("TYPE C:\\CONF\\SERVICES.CFG")
        result("off", "P9SRV=false" in out, "off by default", out)
        out, rc = con.run("P9SRV")
        result("nothing", rc != 0, "no start without a folder", out)
        con.run("MKDIR C:\\SHARED")
        con.run("MKDIR C:\\FIXED")
        con.run("ECHO fixed > C:\\FIXED\\a.txt")
        for line in ("MAX_CLIENTS=40", "LOG=C:\\DATA\\LOGS\\p9srv.log"):
            con.run(f"ECHO {line} >> {CFG}")
        con.run("ECHO P9SRV=true > C:\\CONF\\SERVICES.CFG")
        for line in ("WRITE=Shared=C:\\SHARED", "READ=Fixed=C:\\FIXED, Gone=C:\\NOTHERE",
                     "DRIVES=127.0.0.1/Shared,t=localhost/Fixed"):
            con.run(f"ECHO {line} >> {CFG}")
        reboot()

        # The key, made at the start:
        out, _ = con.run(f"TYPE {KEY}")
        m = re.search(r"\b[0-9a-f]{32}\b", out)
        result("key-made", m, "a key of its own", out)
        key = m.group(0) if m else ""
        c = until(lambda: Client(port, share="Shared", key=key))
        result("key", c, "in with the key")
        result("no-key", fails(13, Client, port, share="Shared"), "refused without it")
        result("wrong-key", fails(None, Client, port, share="Shared", key="wrong" * 5), "hung up on with another")
        result("list", Client(port, attach=False).shares(key) == {"Shared": True, "Fixed": False, "Gone": False},
               "what it shares, told with the key")
        x = Client(port, attach=False)
        result("list-no-key", fails(13, x.shares), "not without it")
        c = Client(port, share="Fixed", key=key)
        f = c.open_path("a.txt")
        result("read", c.read(f, 0, 100).strip() == b"fixed", "a file read")
        result("read-only", all((fails(30, c.open_path, "a.txt", 1), fails(30, c.open_path, "new", 0o101),
                                 fails(30, c.unlink, 0, "a.txt"), fails(30, c.mkdir, 0, "d"))), "READ= can't be written")
        result("outside", fails(2, c.look, "../CONF/P9.KEY") and fails(2, c.look, "..\\CONF\\P9.KEY")
               and fails(2, c.look, "C:/CONF/P9.KEY"), "no way out of the folder")
        result("missing", fails(1002, Client, port, share="Gone", key=key) or fails(2, Client, port, share="Gone", key=key),
               "a folder that isn't there")

        # As the owner of the folder (FAT has none):
        if not re.search(r"^\s*C:.*FAT", con.run("DRIVES")[0], re.M):
            con.run("ECHO x > C:\\SHARED\\roots")
            con.run('ash -c "chmod 600 C:/SHARED/roots"')
            con.run('ash -c "chown 1500:100 C:/SHARED"')
            c = Client(port, share="Shared", key=key)
            c.clunk(c.open_path("own", 0o102))
            c.mkdir(0, "owndir")
            Client(port, share="Fixed", key=key)
            out, _ = con.run('ash -c "ls -l C:/SHARED"')
            result("owner", len(re.findall(r"\s1500\s+100\s.*own", out)) == 2, "new files belong to the owner of the folder", out)
            result("owner-rights", fails(13, c.open_path, "roots"), "root's own files stay closed")
            c.unlink(0, "own")
            c.unlink(0, "owndir", 0x200)
            con.run('ash -c "chown 0:0 C:/SHARED"')
            con.run("DEL -q C:\\SHARED\\roots")

        # ZDOS as its own client (the key is read at boot):
        reboot()
        until(lambda: Client(port, share="Shared", key=key))
        drives, _ = con.run("DRIVES")
        found = {n: m.group(1) for n in ("Shared", "Fixed")
                 if (m := re.search(rf"^\s*([A-Z]):\s+{n}\s+9P\b", drives, re.M))}
        result("drives", len(found) == 2, "both folders as drives", drives)
        result("letters", found.get("Fixed") == "T" and found.get("Shared", "Z") < "T", "T: as assigned, the next free letter for the other", drives)
        if len(found) == 2:
            w, r = found["Shared"], found["Fixed"]
            app = "C:\\SYSTEM\\ZWIN.APP"
            con.run(f"COPY {app} {w}:\\ZWIN.APP")
            out = con.run(f"COMP {app} {w}:\\ZWIN.APP")[0] + con.run(f"COMP {app} C:\\SHARED\\ZWIN.APP")[0]
            result("copy", len(re.findall("compare OK|no differences|identical", out, re.I)) == 2, "a program copied through it, and equal", out)
            out, _ = con.run(f"TYPE {r}:\\a.txt")
            result("type", "fixed" in out.split("\n", 1)[-1], "a file of the read-only drive", out)
            out, rc = con.run(f"DEL {r}:\\a.txt", [(r"\(Y/N\)", "Y")])
            result("keep", "fixed" in con.run("TYPE C:\\FIXED\\a.txt")[0].split("\n", 1)[-1], "not deleted there", out)
            con.run(f'ash -c "rm {w}:/ZWIN.APP"')

        # The rest without a key, at the hands of the project's tests:
        con.run("P9SRV -stop")
        con.run(f"ECHO NO_KEY=true >> {CFG}")
        reboot()
        until(lambda: Client(port))
        said = os.path.join(OUT, "remote.txt")
        with open(said, "w") as f:
            p = subprocess.Popen([sys.executable, os.path.join(TESTS, "tests.py"), "--remote", str(port), "--zdos"],
                                 stdout=f, stderr=subprocess.STDOUT)
            # A full console socket would stop the guest:
            while p.poll() is None:
                con.pump()
        text = open(said).read()
        for line in text.splitlines():
            if line.startswith(("PASS ", "FAIL ")):
                result("remote-" + line[5:], line[0] == "P", "p9srv's test", text.partition(line)[2][:600])
            elif "MB/s" in line:
                print(line)
        out, _ = con.run("TYPE C:\\DATA\\LOGS\\p9srv.log")
        result("log", re.search(r"port 5640, \d folders, no key", out) and "wrong key" in out, "its log", out)
        out, rc = con.run("P9SRV -stop")
        time.sleep(2)
        result("stop", fails(None, Client, port), "stopped", out)
    finally:
        if proc.poll() is None:
            proc.kill()
        proc.wait()
    h.write_results(os.path.join(OUT, "RESULTS.md"), f"P9SRV ({h.NAME})", results)
    sys.exit(1 if h.summary(results) else 0)


if __name__ == "__main__":
    main()
