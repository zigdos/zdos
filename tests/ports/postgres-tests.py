#!/usr/bin/env python3
# PostgreSQL on ZDOS (ports/databases/postgres, its build.sh first, then
# the image): initdb on a FAT disk D: (BIOS: E:), pg_ctl start, psql
# over TCP and the Unix-domain socket (SQL, PL/pgSQL, a conversion, text
# search), pg_dump and a restore into another database, pgbench with 4
# clients on the socket, an immediate stop and the recovery after it,
# pg_ctl stop. One VM with the network.
#   postgres-tests.py [EDITION]   default from ZDOS_EDITION / ZDOS_ARCH
#   (tests/common.py), metal x86_64:
#   ZDOS_EDITION=metal ZDOS_ARCH=arm64 python3 tests/ports/postgres-tests.py
import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
import common  # noqa: E402

OUT = common.suite_dir("postgres-tests")
SLOW = 1 if common.ARCH in ("x86", "x86_64") else 3  # emulated CPUs
L = "E" if common.EDITION == "bios" else "D"  # the test disk
# The SQL in files on the test disk
PSQL = r"psql.app -h localhost -U postgres -X "
SQL = {
    "VERSION.SQL": "select version();",
    "TABLE.SQL": "create table t(i int);\ninsert into t select generate_series(1,10000);\n"
                 "select count(*), sum(i) from t;",
    "PLPGSQL.SQL": "do $$ begin raise notice 'plpgsql %', (select count(*) from t); end $$;",
    "TEXT.SQL": "select convert_to('aeiou', 'LATIN1'), to_tsvector('english', 'running dogs');",
    "COUNT.SQL": "select count(*), sum(i) from t;",
}
START = rf"pg_ctl.app -D {L}:\PGDATA -l {L}:\PG.LOG -w -t 300 start"
RUNS = [
    # name, command, seconds, what it must print
    ("initdb", rf"initdb.app -D {L}:\PGDATA -U postgres -A trust -E UTF8 --no-locale", 900, ["Success"]),
    ("pg_ctl start", START, 400, ["server started"]),
    ("version", PSQL + rf"-f {L}:\VERSION.SQL", 120, ["PostgreSQL 16"]),
    ("Unix-domain socket", rf"psql.app -U postgres -X -f {L}:\VERSION.SQL", 120, ["PostgreSQL 16"]),
    ("SQL", PSQL + rf"-f {L}:\TABLE.SQL", 120, ["10000 | 50005000"]),
    ("PL/pgSQL", PSQL + rf"-f {L}:\PLPGSQL.SQL", 120, ["plpgsql 10000"]),
    ("conversion, text search", PSQL + rf"-f {L}:\TEXT.SQL", 120, ["\\x6165696f75", "'dog':2 'run':1"]),
    ("pg_dump", rf"pg_dump.app -h localhost -U postgres -t t -f {L}:\T.SQL postgres", 300, []),
    ("createdb", r"createdb.app -h localhost -U postgres copy", 120, []),
    ("restore", rf"psql.app -h localhost -U postgres -X -q -d copy -f {L}:\T.SQL", 300, []),
    ("restored", PSQL + rf"-d copy -f {L}:\COUNT.SQL", 120, ["10000 | 50005000"]),
    ("pgbench -i", r"pgbench.app -h localhost -U postgres -i -s 1 postgres", 600, ["done in"]),
    ("pgbench, 4 clients", r"pgbench.app -U postgres -c 4 -t 50 postgres", 600,
     ["200/200", "failed transactions: 0"]),
    ("immediate stop", rf"pg_ctl.app -D {L}:\PGDATA -m immediate -w stop", 300, ["server stopped"]),
    ("recovery", START, 400, ["server started"]),
    ("after recovery", PSQL + rf"-f {L}:\COUNT.SQL", 120, ["10000 | 50005000"]),
    ("pg_ctl stop", rf"pg_ctl.app -D {L}:\PGDATA -w stop", 300, ["server stopped"]),
]


def main():
    os.makedirs(OUT, exist_ok=True)
    disk = os.path.join(OUT, "pgdisk.img")
    with open(disk, "wb") as f:
        f.truncate(1 << 30)
    subprocess.run(["mkfs.fat", "-F", "32", "-n", "PGDISK", disk], check=True, stdout=subprocess.DEVNULL)
    for name, text in SQL.items():
        path = os.path.join(OUT, name)
        with open(path, "w") as f:
            f.write(text + "\n")
        subprocess.run(["mcopy", "-o", "-i", disk, path, "::/" + name], check=True)
    sock, ser = os.path.join(OUT, "monitor"), os.path.join(OUT, "serial")
    for s in (sock, ser):
        if os.path.exists(s):
            os.remove(s)
    args = common.machine_args(sock, disk, OUT)
    args[args.index("-m") + 1] = "1G"
    if common.EDITION == "bios":
        # a Pentium 4: the x86 build needs SSE2
        args[args.index("-cpu") + 1] = ("pentium3,+sse2,vendor=GenuineIntel,family=15,model=2,stepping=9,"
                                        "xlevel=0x80000004,model-id=Intel(R) Pentium(R) 4 CPU 2.80GHz")
    k = args.index("-net")
    args[k:k + 2] = ["-netdev", "user,id=n0", "-device", "e1000,netdev=n0"]
    args += ["-serial", f"unix:{ser},server,nowait"]
    vm = subprocess.Popen(args, cwd=OUT, stdout=subprocess.DEVNULL, stderr=open(os.path.join(OUT, "qemu.err"), "w"))
    passed = 0
    try:
        con = common.Console(ser, os.path.join(OUT, "serial.log"))
        if not con.wait_prompt(0, 180 * SLOW):
            raise SystemExit("no prompt: " + con.text()[-2000:])
        time.sleep(5)  # DHCP
        con.run(f"{L}:", timeout=30)
        for name, cmd, limit, want in RUNS:
            start = time.time()
            out, rc = con.run(cmd, timeout=limit * SLOW)
            missing = [w for w in want if w not in out]
            ok = rc == 0 and not missing
            passed += ok
            print(f"{'ok  ' if ok else 'FAIL'} {name} ({time.time() - start:.0f} s, exit {rc})", flush=True)
            for m in missing:
                print(f"     missing: {m}")
            if rc is None:
                break
        out, _ = con.run(rf"TYPE {L}:\PG.LOG", timeout=60)
        for line in out.splitlines():
            if "FATAL" in line or "PANIC" in line or "ERROR" in line:
                print("     log: " + line.strip())
    finally:
        vm.kill()
        vm.wait()
    print(f"{passed} of {len(RUNS)} passed; serial log: {os.path.relpath(os.path.join(OUT, 'serial.log'), common.ROOT)}")
    sys.exit(0 if passed == len(RUNS) else 1)


main()
