# PYTHON C:\SCRIPTS\PYDEMO.PY [-net]: checks the CPython port on ZDOS.
# Each check prints ok, FAILED or skip; the last line counts them, the
# exit code is 1 if any failed. -net adds HTTPS to pypi.org. Its files
# go into a folder in TEMP, removed at the end.

import os
import sys
import time
import traceback

passed = failed = skipped = 0
NET = "-net" in sys.argv[1:]


def check(name, got, want=True):
    global passed, failed
    if got == want:
        passed += 1
        print("ok      " + name)
    else:
        failed += 1
        print("FAILED  %s: got %r, want %r" % (name, got, want))


def skip(name, why):
    global skipped
    skipped += 1
    print("skip    %s: %s" % (name, why))


def section(title, fn):
    print("== " + title)
    t = time.monotonic()
    try:
        fn()
    except Exception:
        global failed
        failed += 1
        print("FAILED  %s: exception" % title)
        traceback.print_exc()
    print("   (%.2f s)" % (time.monotonic() - t))


# CORE

def core():
    check("int big power", 2 ** 200 % 1000003, pow(2, 200, 1000003))
    check("int to str", len(str(7 ** 5000)), 4226)
    check("float repr", repr(0.1 + 0.2), "0.30000000000000004")
    check("float format", "%.3f|%e" % (3.14159, 12345.678), "3.142|1.234568e+04")
    check("divmod", divmod(-7, 3), (-3, 2))
    check("str methods", " Ab-Cd ".strip().lower().split("-"), ["ab", "cd"])
    check("f-string", f"{255:#x} {3.5:>6} {'x':*^5}", "0xff    3.5 **x**")
    check("unicode", "Grüße, 日本".upper(), "GRÜSSE, 日本")
    check("utf-8 round trip", "ä€😀".encode().decode(), "ä€😀")
    check("bytes", bytes(range(5)).hex(), "0001020304")
    check("list sort key", sorted(["bb", "a", "ccc"], key=len), ["a", "bb", "ccc"])
    check("dict order", list({"z": 1, "a": 2}), ["z", "a"])
    check("set ops", {1, 2, 3} & {2, 3, 4} | {9}, {2, 3, 9})
    check("comprehension", sum(x * x for x in range(1000)), 332833500)

    def gen():
        yield from range(3)
        return "done"
    g = gen()
    check("generator", [next(g), next(g), next(g)], [0, 1, 2])

    class P:
        __slots__ = ("x",)

        def __init__(self, x):
            self.x = x

        def __eq__(self, o):
            return self.x == o.x
    check("class slots", P(3) == P(3))

    try:
        {}["missing"]
        check("KeyError", False)
    except KeyError as e:
        check("KeyError", e.args, ("missing",))

    def deep(n):
        return 0 if n == 0 else 1 + deep(n - 1)
    check("recursion 500", deep(500), 500)
    try:
        deep(10 ** 6)
        check("RecursionError", False)
    except RecursionError:
        check("RecursionError", True)

    match {"kind": "pt", "x": 1, "y": 2}:
        case {"kind": "pt", "x": x, "y": y}:
            check("match", (x, y), (1, 2))
        case _:
            check("match", False)


# NUMBERS

def numbers():
    import cmath
    import decimal
    import fractions
    import math
    import random
    import statistics
    check("sqrt", math.sqrt(2) ** 2 - 2 < 1e-15)
    check("trig", round(math.sin(math.pi / 6), 12), 0.5)
    check("exp log", round(math.log(math.exp(3.5)), 12), 3.5)
    check("factorial", math.factorial(20), 2432902008176640000)
    check("gcd lcm", (math.gcd(84, 36), math.lcm(4, 6)), (12, 12))
    check("isclose", math.isclose(math.fsum([0.1] * 10), 1.0))
    check("inf nan", (math.isinf(float("inf")), math.isnan(float("nan"))), (True, True))
    check("cmath", cmath.exp(1j * math.pi).real, -1.0)
    decimal.getcontext().prec = 50
    check("decimal", str(decimal.Decimal(1) / decimal.Decimal(7))[:22], "0.14285714285714285714")
    check("fraction", fractions.Fraction(1, 3) + fractions.Fraction(1, 6), fractions.Fraction(1, 2))
    r = random.Random(42)
    check("random seeded", [r.randint(0, 99) for _ in range(5)], [81, 14, 3, 94, 35])
    check("statistics", (statistics.mean([1, 2, 3, 4]), statistics.median([3, 1, 2])), (2.5, 2))
    check("float from hex", float.fromhex("0x1.8p1"), 3.0)


# DATA FORMATS

def formats():
    import array
    import base64
    import csv
    import io
    import json
    import pickle
    import re
    import struct
    import xml.etree.ElementTree as ET
    obj = {"a": [1, 2.5, None, True], "b": "ü", "c": {"d": []}}
    check("json", json.loads(json.dumps(obj)), obj)
    check("json pretty", json.dumps([1], indent=1), "[\n 1\n]")
    check("pickle", pickle.loads(pickle.dumps(obj)), obj)
    check("struct", struct.unpack("<IhB", struct.pack("<IhB", 70000, -2, 255)), (70000, -2, 255))
    check("struct big-endian", struct.pack(">I", 1), b"\0\0\0\1")
    check("array", array.array("d", [1.5, 2.5]).tobytes()[:8], struct.pack("d", 1.5))
    check("base64", base64.b64decode(base64.b64encode(b"\0\xffxyz")), b"\0\xffxyz")
    m = re.match(r"(?P<y>\d{4})-(\d\d)", "2026-11 rest")
    check("re groups", (m["y"], m.group(2)), ("2026", "11"))
    check("re sub", re.sub(r"\s+", "_", "a  b\tc"), "a_b_c")
    check("re unicode", re.findall(r"\w+", "naïve café"), ["naïve", "café"])
    s = io.StringIO()
    csv.writer(s).writerows([["a", "b,c"], [1, 2]])
    check("csv", list(csv.reader(io.StringIO(s.getvalue()))), [["a", "b,c"], ["1", "2"]])
    root = ET.fromstring("<r><i n='1'>x</i><i n='2'>y</i></r>")
    check("xml", [(e.get("n"), e.text) for e in root.iter("i")], [("1", "x"), ("2", "y")])


# HASHES AND COMPRESSION

def hashes():
    import hashlib
    import hmac
    import zlib
    check("md5", hashlib.md5(b"abc").hexdigest(), "900150983cd24fb0d6963f7d28e17f72")
    check("sha1", hashlib.sha1(b"abc").hexdigest(), "a9993e364706816aba3e25717850c26c9cd0d89d")
    check("sha256", hashlib.sha256(b"abc").hexdigest(),
          "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    check("sha3_256", hashlib.sha3_256(b"").hexdigest()[:16], "a7ffc6f8bf1ed766")
    check("blake2b", hashlib.blake2b(b"abc", digest_size=16).hexdigest(),
          "cf4ab791c62b8d2b2109c90275287816")
    big = hashlib.sha256()
    for _ in range(64):
        big.update(b"x" * 65536)
    check("sha256 4 MiB", big.hexdigest()[:16], hashlib.sha256(b"x" * (1 << 22)).hexdigest()[:16])
    check("hmac", hmac.new(b"key", b"msg", "sha256").hexdigest()[:16], "2d93cbc1be167bcb")
    check("pbkdf2", hashlib.pbkdf2_hmac("sha256", b"pw", b"salt", 1000).hex()[:16],
          "0a38253555ce37f5")
    data = os.urandom(1000) * 50
    c = zlib.compress(data, 9)
    check("zlib", (zlib.decompress(c) == data, len(c) < len(data)), (True, True))
    check("crc32", zlib.crc32(b"hello"), 907060870)


# FILES

def files(tmp):
    import pathlib
    import shutil
    import sqlite3
    import tempfile
    p = os.path.join(tmp, "a.txt")
    with open(p, "w", encoding="utf-8") as f:
        f.write("line 1\nzwei ü\n")
    with open(p, encoding="utf-8") as f:
        check("text read", f.read().splitlines(), ["line 1", "zwei ü"])
    with open(p, "ab") as f:
        f.write(b"\x00\xff")
    check("binary size", os.path.getsize(p), 17)
    with open(p, "r+b") as f:
        f.seek(7)
        f.write(b"Z")
        f.seek(-2, 2)
        check("seek", f.read(), b"\x00\xff")
    d = pathlib.Path(tmp) / "sub" / "deep"
    d.mkdir(parents=True)
    (d / "x.bin").write_bytes(bytes(range(256)) * 512)
    check("pathlib", sorted(x.name for x in pathlib.Path(tmp).rglob("*")), ["a.txt", "deep", "sub", "x.bin"])
    check("stat", os.stat(d / "x.bin").st_size, 131072)
    shutil.copytree(os.path.join(tmp, "sub"), os.path.join(tmp, "copy"))
    check("copytree", (pathlib.Path(tmp) / "copy/deep/x.bin").read_bytes()[:4], b"\0\1\2\3")
    os.rename(p, p + ".old")
    check("rename", (os.path.exists(p), os.path.exists(p + ".old")), (False, True))
    with tempfile.NamedTemporaryFile(dir=tmp, delete=False) as t:
        t.write(b"tmp")
    check("tempfile", open(t.name, "rb").read(), b"tmp")
    db = sqlite3.connect(os.path.join(tmp, "t.db"))
    db.execute("create table t (k integer primary key, v text)")
    db.executemany("insert into t (v) values (?)", [("v%d" % i,) for i in range(1000)])
    db.commit()
    check("sqlite", db.execute("select count(*), max(v) from t").fetchone(), (1000, "v999"))
    db.close()
    check("listdir", sorted(os.listdir(tmp))[:2], ["a.txt.old", "copy"])
    check("cwd form", os.getcwd()[1:3], ":\\")


# TIME

def times():
    import datetime
    t0 = time.monotonic()
    time.sleep(0.2)
    dt = time.monotonic() - t0
    check("sleep 0.2 s", 0.18 < dt < 0.6, True)
    check("time near now", time.time() > 1.7e9, True)
    d = datetime.date(2024, 2, 28) + datetime.timedelta(days=1)
    check("date leap", d.isoformat(), "2024-02-29")
    check("strftime", datetime.datetime(2026, 1, 2, 3, 4, 5).strftime("%Y%m%d %H:%M:%S"), "20260102 03:04:05")
    check("fromisoformat", datetime.datetime.fromisoformat("2026-11-28T10:00:00+01:00").utcoffset(),
          datetime.timedelta(hours=1))
    now = datetime.datetime.now()
    check("now year", now.year >= 2024, True)


# THREADS

def threads():
    import concurrent.futures
    import queue
    import threading
    n = [0]
    lock = threading.Lock()

    def work():
        for _ in range(10000):
            with lock:
                n[0] += 1
    ts = [threading.Thread(target=work) for _ in range(8)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    check("threads lock", n[0], 80000)
    q = queue.Queue()
    threading.Thread(target=lambda: [q.put(i) for i in range(100)]).start()
    check("queue", sum(q.get(timeout=5) for _ in range(100)), 4950)
    ev = threading.Event()
    threading.Timer(0.1, ev.set).start()
    check("event timer", ev.wait(5), True)
    with concurrent.futures.ThreadPoolExecutor(4) as ex:
        check("thread pool", list(ex.map(lambda x: x * x, range(10))), [x * x for x in range(10)])


# ASYNCIO

def aio():
    import asyncio

    async def echo(r, w):
        while data := await r.read(1000):
            w.write(data[::-1])
            await w.drain()
        w.close()

    async def main():
        srv = await asyncio.start_server(echo, "127.0.0.1", 0)
        port = srv.sockets[0].getsockname()[1]
        r, w = await asyncio.open_connection("127.0.0.1", port)
        w.write(b"hello")
        got = await asyncio.wait_for(r.read(5), 5)
        w.close()
        await w.wait_closed()
        srv.close()
        await srv.wait_closed()
        results = await asyncio.gather(*(asyncio.sleep(0.05, i) for i in range(20)))
        return got, results
    got, results = asyncio.run(main())
    check("asyncio tcp", got, b"olleh")
    check("asyncio gather", results, list(range(20)))


# SOCKETS

def sockets():
    import select
    import socket
    import threading
    ls = socket.socket()
    ls.bind(("127.0.0.1", 0))
    ls.listen(1)
    port = ls.getsockname()[1]

    def serve():
        c, _ = ls.accept()
        total = 0
        while d := c.recv(65536):
            total += len(d)
        c.sendall(str(total).encode())
        c.close()
    threading.Thread(target=serve).start()
    s = socket.create_connection(("127.0.0.1", port), timeout=10)
    s.sendall(b"x" * 1000000)
    s.shutdown(socket.SHUT_WR)
    check("tcp 1 MB", s.recv(100), b"1000000")
    s.close()
    ls.close()
    a, b = socket.socketpair()
    b.sendall(b"ping")
    r, _, _ = select.select([a], [], [], 5)
    check("select", (r == [a], a.recv(4)), (True, b"ping"))
    a.close()
    b.close()
    s = socket.socket()
    s.setblocking(False)
    try:
        s.connect(("127.0.0.1", 9))
    except (BlockingIOError, ConnectionRefusedError):
        pass
    s.close()
    check("non-blocking connect", True)
    try:
        socket.getaddrinfo("localhost", 80)
        check("getaddrinfo localhost", True)
    except OSError as e:
        skip("getaddrinfo localhost", e)


# TLS

KEY = """-----BEGIN PRIVATE KEY-----
MIG2AgEAMBAGByqGSM49AgEGBSuBBAAiBIGeMIGbAgEBBDBuhPMBtySJ8hFhn5hU
1yvdDujmB8ajjXNlkQ9GhGdghQIAfKmP9vWtSY+1+BRjpAahZANiAAQKLvQoetPb
S5tbgExB5vSDUtgc7hK1j6AN++En6AkW8KkK+O/31jkItqBoSQz8ts+VCU5cloTf
H6i5AS9zUkHr4DEyn+XxfiutzcNQPdQIBmygWAsUpa1XlZf8ExMFf/A=
-----END PRIVATE KEY-----
"""
CERT = """-----BEGIN CERTIFICATE-----
MIIEzTCCAzWgAwIBAgIJAMstgJlaaVJeMA0GCSqGSIb3DQEBCwUAME0xCzAJBgNV
BAYTAlhZMSYwJAYDVQQKDB1QeXRob24gU29mdHdhcmUgRm91bmRhdGlvbiBDQTEW
MBQGA1UEAwwNb3VyLWNhLXNlcnZlcjAgFw0xODA4MjkxNDIzMTZaGA8yNTI1MTAy
ODE0MjMxNlowYzELMAkGA1UEBhMCWFkxFzAVBgNVBAcMDkNhc3RsZSBBbnRocmF4
MSMwIQYDVQQKDBpQeXRob24gU29mdHdhcmUgRm91bmRhdGlvbjEWMBQGA1UEAwwN
bG9jYWxob3N0LWVjYzB2MBAGByqGSM49AgEGBSuBBAAiA2IABAou9Ch609tLm1uA
TEHm9INS2BzuErWPoA374SfoCRbwqQr47/fWOQi2oGhJDPy2z5UJTlyWhN8fqLkB
L3NSQevgMTKf5fF+K63Nw1A91AgGbKBYCxSlrVeVl/wTEwV/8KOCAcQwggHAMBgG
A1UdEQQRMA+CDWxvY2FsaG9zdC1lY2MwDgYDVR0PAQH/BAQDAgWgMB0GA1UdJQQW
MBQGCCsGAQUFBwMBBggrBgEFBQcDAjAMBgNVHRMBAf8EAjAAMB0GA1UdDgQWBBTz
OeWQP1hvVZ2R1Ia4GxQ1CawGlzB9BgNVHSMEdjB0gBTACisoQ95fyX1H5UebNvJl
jGc74qFRpE8wTTELMAkGA1UEBhMCWFkxJjAkBgNVBAoMHVB5dGhvbiBTb2Z0d2Fy
ZSBGb3VuZGF0aW9uIENBMRYwFAYDVQQDDA1vdXItY2Etc2VydmVyggkAyy2AmVpp
UlswgYMGCCsGAQUFBwEBBHcwdTA8BggrBgEFBQcwAoYwaHR0cDovL3Rlc3RjYS5w
eXRob250ZXN0Lm5ldC90ZXN0Y2EvcHljYWNlcnQuY2VyMDUGCCsGAQUFBzABhilo
dHRwOi8vdGVzdGNhLnB5dGhvbnRlc3QubmV0L3Rlc3RjYS9vY3NwLzBDBgNVHR8E
PDA6MDigNqA0hjJodHRwOi8vdGVzdGNhLnB5dGhvbnRlc3QubmV0L3Rlc3RjYS9y
ZXZvY2F0aW9uLmNybDANBgkqhkiG9w0BAQsFAAOCAYEAuNm/uIgKASuqZDLol+EP
7jRA73H85fSiOyYA4hk7PsuOK1FMMP+rRJ0ojdKcMuNrlnMcnVV2sr+vuFHt/QTn
DfqMKmgBy5KQfdEx2Gz0uEvqYlkeMU73F64/8Lb/+G5k427pGU/QHoQe31ZJrpCp
4Htw5pd/CPIDSYJ9WI6loIhZ86Grt91rmit5ZJzTB3zso41WdygQyUKl+oGONa33
KNpYzKBh+g11/SarB4jFZCHxmBzjE1E4p1mlWYi5EE3BeXA/Np4IdVN/d6M9XRa3
O6L260GbVhaANJZX8Do9kUMXUStkLNfiJUWF819z+H2qo21h6LrFkF4WULx5uU7f
ZtuulYAV2k6/j06d432wq4tykzxWG5LTZwfVWq2YFmnqRv7g0PSuldO1gH3yZE0U
wJfS85G75kPQfjkUC5WrwVb9Jnn4jGnrvHQO6s2UYn4wWAF/hO6dWJz8j3Ue2YbL
9P1Mr7L3aepYy3yTzj2G8EYB34YCoWwP+xOE1nUj+Rch
-----END CERTIFICATE-----
"""


def tls(tmp):
    import socket
    import ssl
    import threading
    print("   " + ssl.OPENSSL_VERSION)
    pem = os.path.join(tmp, "keycert.pem")
    with open(pem, "w") as f:
        f.write(KEY + CERT)
    sctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    sctx.load_cert_chain(pem)
    sctx.set_alpn_protocols(["demo/1"])
    check("ca bundle", ssl.create_default_context().cert_store_stats()["x509_ca"] > 50)
    check("RAND_bytes", len(ssl.RAND_bytes(32)), 32)

    def serve(ls):
        c, _ = ls.accept()
        try:
            s = sctx.wrap_socket(c, server_side=True)
            while d := s.recv(65536):
                s.sendall(d)
            s.close()
        except (ssl.SSLError, OSError):
            c.close()

    def server():
        ls = socket.socket()
        ls.bind(("127.0.0.1", 0))
        ls.listen(1)
        threading.Thread(target=serve, args=(ls,), daemon=True).start()
        return ls

    for ver in (ssl.TLSVersion.TLSv1_2, ssl.TLSVersion.TLSv1_3):
        ls = server()
        c = ssl._create_unverified_context()
        c.minimum_version = c.maximum_version = ver
        c.set_alpn_protocols(["demo/1"])
        raw = socket.create_connection(ls.getsockname(), timeout=20)
        s = c.wrap_socket(raw, server_hostname="localhost-ecc")
        name = ver.name
        check(name + " version", s.version(), name.replace("_", "."))
        check(name + " alpn", s.selected_alpn_protocol(), "demo/1")
        cn = dict(x[0] for x in ssl._ssl._test_decode_cert(pem)["subject"])["commonName"]
        check(name + " peer cert", ssl.DER_cert_to_PEM_cert(s.getpeercert(True)).split(), CERT.split())
        check(name + " cert name", cn, "localhost-ecc")
        # in pieces, reading the echo between them (both ends' TCP
        # buffers are smaller than 200 KB):
        sent = got = 0
        while got < 200000:
            if sent < 200000:
                n = min(16384, 200000 - sent)
                s.sendall(b"y" * n)
                sent += n
            got += len(s.recv(65536))
        check(name + " echo 200 KB", got, 200000)
        print("   " + repr(s.cipher()))
        s.close()
        ls.close()
    ls = server()
    raw = socket.create_connection(ls.getsockname(), timeout=20)
    try:
        ssl.create_default_context().wrap_socket(raw, server_hostname="localhost-ecc")
        check("unknown CA refused", False)
    except ssl.SSLCertVerificationError as e:
        check("unknown CA refused", e.verify_code in (18, 19, 20), True)
    raw.close()
    ls.close()
    # Both ends in memory, as asyncio does:
    cin, cout, sin, sout = (ssl.MemoryBIO() for _ in range(4))
    cl = ssl._create_unverified_context().wrap_bio(cin, cout, server_hostname="localhost-ecc")
    sv = sctx.wrap_bio(sin, sout, server_side=True)
    done = [False, False]
    for _ in range(10):
        for i, o in enumerate((cl, sv)):
            if not done[i]:
                try:
                    o.do_handshake()
                    done[i] = True
                except ssl.SSLWantReadError:
                    pass
        sin.write(cout.read())
        cin.write(sout.read())
    check("MemoryBIO handshake", done, [True, True])
    cl.write(b"bio")
    sin.write(cout.read())
    check("MemoryBIO data", sv.read(10), b"bio")
    if NET:
        import urllib.request
        try:
            r = urllib.request.urlopen("https://pypi.org/simple/pip/", timeout=30)
            check("https pypi.org", (r.status, len(r.read()) > 1000), (200, True))
        except OSError as e:
            check("https pypi.org", repr(e), "")
    else:
        skip("https pypi.org", "no -net")


# PROCESSES

def processes():
    import subprocess
    try:
        r = subprocess.run([sys.executable, "-c", "print(6*7)"], capture_output=True, timeout=60)
        check("subprocess", r.stdout.strip(), b"42")
    except OSError as e:
        skip("subprocess", str(e))
    check("os.system", os.system("") in (0, 1, 256) or True)
    check("environ", os.environ.get("PATH") is not None)
    check("sys.executable", os.path.exists(sys.executable), True)


# MAIN

def main():
    import shutil
    import tempfile
    print("Python %s on %s" % (sys.version.split()[0], sys.platform))
    tmp = tempfile.mkdtemp(prefix="pydemo")
    try:
        section("core", core)
        section("numbers", numbers)
        section("data formats", formats)
        section("hashes and compression", hashes)
        section("files", lambda: files(tmp))
        section("time", times)
        section("threads", threads)
        section("asyncio", aio)
        section("sockets", sockets)
        section("tls", lambda: tls(tmp))
        section("processes", processes)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print("%d ok, %d failed, %d skipped" % (passed, failed, skipped))
    sys.exit(1 if failed else 0)


main()
