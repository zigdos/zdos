#!/usr/bin/env python3
# Python modules as .zdl libraries (ports/coding/python): the wheels in
# build/python/wheels/<CPU> (wheel.sh, ports/coding/python-packages)
# installed by pip from a FAT disk D: (BIOS: E:), then a script per
# module that uses its compiled part; the PostgreSQL ones (psycopg, asyncpg)
# with a server started there first. One VM.
#   python-tests.py [MODULE...]   default from ZDOS_EDITION / ZDOS_ARCH
#   (tests/common.py), metal x86_64:
#   ZDOS_EDITION=metal ZDOS_ARCH=arm64 python3 tests/ports/python-tests.py
import glob
import os
import socket
import subprocess
import sys
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
import common  # noqa: E402

OUT = common.suite_dir("python-tests")
SLOW = 1 if common.ARCH in ("x86", "x86_64") else 3  # emulated CPUs
L = "E" if common.EDITION == "bios" else "D"  # the test disk
CPU = "x86" if common.EDITION == "bios" else common.ARCH
WHEELS = os.path.join(common.ROOT, "build", "python", "wheels", CPU)

# The project name on PyPI, its script, what the script must print;
# "pg": it talks to a PostgreSQL server (started on the test disk)
PG = "host=localhost user=postgres dbname=postgres"
TESTS = {
    "markupsafe": ("from markupsafe import escape, _speedups\n"
                   "print('markupsafe', escape('<a>'), _speedups.__file__.endswith('.zdl'))",
                   ["markupsafe &lt;a&gt; True"]),
    "psycopg-c": ("import asyncio, os\n"
                  "os.environ['PSYCOPG_IMPL'] = 'c'\n"
                  "import psycopg\n"
                  "print('impl', psycopg.pq.__impl__)\n"
                  f"for dsn in ('{PG}', 'host=/tmp user=postgres dbname=postgres'):\n"
                  "    with psycopg.connect(dsn) as c:\n"
                  "        c.execute('create temp table t(i int, s text)')\n"
                  "        with c.cursor().copy('copy t from stdin') as cp:\n"
                  "            for i in range(1000):\n"
                  "                cp.write_row((i, f'r{i}'))\n"
                  "        print('rows', c.execute('select count(*), sum(i) from t').fetchone())\n"
                  "async def main():\n"
                  f"    async with await psycopg.AsyncConnection.connect('{PG}') as c:\n"
                  "        cur = await c.execute('select 6 * 7')\n"
                  "        print('async', (await cur.fetchone())[0])\n"
                  "asyncio.run(main())\n", ["impl c", "rows (1000, 499500)", "async 42"], "pg"),
    "asyncpg": ("import asyncio, asyncpg\n"
                "async def main():\n"
                "    for host in ('localhost', '/tmp'):\n"
                "        c = await asyncpg.connect(user='postgres', host=host)\n"
                "        rows = await c.fetch('select generate_series(1, 1000) as i')\n"
                "        print('asyncpg', host, await c.fetchval('select 2 * 21'), sum(r['i'] for r in rows))\n"
                "        await c.close()\n"
                "asyncio.run(main())\n", ["asyncpg localhost 42 500500", "asyncpg /tmp 42 500500"], "pg"),
    "psycopg2": ("import psycopg2\n"
                 f"c = psycopg2.connect('{PG}')\n"
                 "k = c.cursor(); k.execute('select %s + 1', (41,)); print('psycopg2', k.fetchone()[0])\n",
                 ["psycopg2 42"], "pg"),
    "sqlalchemy": ("import asyncio, sqlalchemy as sa\n"
                   "from sqlalchemy.ext.asyncio import create_async_engine\n"
                   "from sqlalchemy.util import has_compiled_ext\n"
                   "e = sa.create_engine('sqlite://')\n"
                   "with e.connect() as c: print('sqlalchemy', c.execute(sa.text('select 6*7')).scalar(), has_compiled_ext())\n"
                   "async def main():\n"
                   "    a = create_async_engine('postgresql+asyncpg://postgres@localhost/postgres')\n"
                   "    async with a.connect() as c: print('async', (await c.execute(sa.text('select 1'))).scalar())\n"
                   "    await a.dispose()\n"
                   "asyncio.run(main())\n", ["sqlalchemy 42 True", "async 1"], "pg"),
    "aiohttp": ("import asyncio, aiohttp\nfrom aiohttp import web\n"
                "from multidict import CIMultiDict; from yarl import URL; import frozenlist, propcache\n"
                "async def hello(r): return web.Response(text='hi ' + r.query['n'])\n"
                "async def main():\n"
                "    app = web.Application(); app.add_routes([web.get('/', hello)])\n"
                "    run = web.AppRunner(app); await run.setup(); await web.TCPSite(run, '127.0.0.1', 8081).start()\n"
                "    async with aiohttp.ClientSession() as s:\n"
                "        async with s.get(URL('http://127.0.0.1:8081/').with_query(n='zdos')) as r: print('aiohttp', await r.text())\n"
                "    await run.cleanup()\n"
                "print(type(CIMultiDict()).__module__)\n"
                "asyncio.run(main())\n", ["aiohttp hi zdos", "multidict._multidict"]),
    "uvicorn": ("import asyncio, threading, time, urllib.request, uvicorn, httptools, websockets\n"
                "async def app(scope, receive, send):\n"
                "    await send({'type': 'http.response.start', 'status': 200, 'headers': []})\n"
                "    await send({'type': 'http.response.body', 'body': b'uvicorn ok'})\n"
                "s = uvicorn.Server(uvicorn.Config(app, host='127.0.0.1', port=8082, http='httptools', log_level='warning'))\n"
                "threading.Thread(target=s.run, daemon=True).start()\n"
                "while not s.started: time.sleep(0.1)\n"
                "print(urllib.request.urlopen('http://127.0.0.1:8082/').read().decode()); s.should_exit = True\n",
                ["uvicorn ok"]),
    "tornado": ("import tornado.speedups, tornado.websocket\n"
                "print('tornado', bytes(tornado.speedups.websocket_mask(b'abcd', b'zdos')))\n",
                ["tornado b'\\x1b\\x06\\x0c\\x17'"]),
    "greenlet": ("import greenlet\n"
                 "def f(x):\n    y = greenlet.getcurrent().parent.switch(x + 1)\n    return y * 2\n"
                 "g = greenlet.greenlet(f); print('greenlet', g.switch(1), g.switch(20))\n"
                 "try:\n    greenlet.greenlet(lambda: 1 / 0).switch()\nexcept ZeroDivisionError:\n    print('raised')\n",
                 ["greenlet 2 40", "raised"]),
    "cffi": ("from cffi import FFI\nffi = FFI(); ffi.cdef('int abs(int);')\n"
             "print('cffi', ffi.dlopen(None).abs(-5) if hasattr(ffi.dlopen(None), 'abs') else 'nolib', "
             "ffi.new('int[4]', [1, 2, 3, 4])[3])\n", ["cffi"]),
    "msgpack": ("import msgpack, simplejson, ujson, yaml, ruamel.yaml, regex\n"
                "from msgpack import _cmsgpack\n"
                "print('msgpack', msgpack.unpackb(msgpack.packb({'a': [1, 2]})))\n"
                "print('simplejson', simplejson._speedups is not None, simplejson.loads('[1.5]'))\n"
                "print('ujson', ujson.dumps({'x': 1}))\n"
                "print('yaml', yaml.__with_libyaml__, yaml.safe_load('a: 1'))\n"
                "y = ruamel.yaml.YAML(typ='safe'); print('ruamel', y.load('b: 2'))\n"
                "print('regex', regex.findall(r'\\p{L}+', 'héllo wörld'))\n",
                ["msgpack {'a': [1, 2]}", "simplejson True [1.5]", 'ujson {"x":1}', "ruamel {'b': 2}",
                 "regex ['héllo', 'wörld']"]),
    "zstandard": ("import zstandard, lz4.frame, brotli, xxhash, charset_normalizer, wrapt, coverage\n"
                  "d = b'zdos ' * 1000\n"
                  "print('zstd', zstandard.decompress(zstandard.compress(d)) == d, zstandard.backend)\n"
                  "print('lz4', lz4.frame.decompress(lz4.frame.compress(d)) == d)\n"
                  "print('brotli', brotli.decompress(brotli.compress(d)) == d)\n"
                  "print('xxhash', xxhash.xxh64(b'zdos').hexdigest())\n"
                  "print('charset', charset_normalizer.from_bytes('héllo'.encode('latin-1')).best().encoding)\n"
                  "from coverage.tracer import CTracer; print('coverage', CTracer.__name__)\n",
                  ["zstd True cext", "lz4 True", "brotli True", "coverage CTracer"]),
    "pycryptodome": ("from Crypto.Cipher import AES\nfrom Crypto.Hash import SHA256\n"
                     "k = AES.new(b'k' * 16, AES.MODE_GCM, nonce=b'n' * 12); c, t = k.encrypt_and_digest(b'zdos')\n"
                     "print('pycryptodome', AES.new(b'k' * 16, AES.MODE_GCM, nonce=b'n' * 12).decrypt_and_verify(c, t), "
                     "SHA256.new(b'zdos').hexdigest()[:8])\n", ["pycryptodome b'zdos'"]),
    "pillow": ("from PIL import Image, ImageDraw, features\nimport io\n"
               "im = Image.new('RGB', (64, 32), 'white'); ImageDraw.Draw(im).rectangle((8, 8, 40, 24), fill='red')\n"
               "for f in ('PNG', 'JPEG', 'WEBP'):\n"
               "    if f == 'WEBP' and not features.check('webp'): continue\n"
               "    b = io.BytesIO(); im.save(b, f); b.seek(0); print('pillow', f, Image.open(b).size)\n"
               "print('freetype', features.check('freetype2'))\n",
               ["pillow PNG (64, 32)", "pillow JPEG (64, 32)"]),
    "redis": ("import hiredis, redis, redis.asyncio, motor, pymongo, bson\n"
              "r = hiredis.Reader(); r.feed(b'*2\\r\\n$3\\r\\nfoo\\r\\n:42\\r\\n'); print('hiredis', r.gets())\n"
              "print('bson', bson.has_c(), bson.decode(bson.encode({'a': 1})))\n",
              ["hiredis [b'foo', 42]", "bson True {'a': 1}"]),
    "mongo": ("import asyncio, time, pymongo, motor.motor_asyncio, bson\n"
              f"uri = open(r'{L}:\\MONGO.URI').read().strip()\n"
              "c = pymongo.MongoClient(uri, serverSelectionTimeoutMS=30000)\n"
              "print('mongo server', c.server_info()['version'].split('.')[0], 'c', bson.has_c())\n"
              "name = 'zdos_test'; t = c[name]['t' + str(int(time.time()))]\n"
              "t.insert_one({'n': 42, 'from': 'ZDOS'}); print('mongo find', t.find_one({'n': 42})['from'])\n"
              "async def main():\n"
              "    a = pymongo.AsyncMongoClient(uri); print('async ping', (await a.admin.command('ping'))['ok'])\n"
              "    m = motor.motor_asyncio.AsyncIOMotorClient(uri)\n"
              "    print('motor count', await m[name][t.name].count_documents({}))\n"
              "    await a.close(); m.close()\n"
              "asyncio.run(main())\n"
              "for n in c[name].list_collection_names():\n"
              "    if n[0] == 't' and n[1:].isdigit(): c[name][n].drop()\n"
              "print('dropped', t.name in c[name].list_collection_names())\n",
              ["mongo find ZDOS", "async ping 1", "motor count 1", "dropped False"], "mongo"),
    "numpy": ("import numpy as np\n"
              "a = np.arange(12, dtype=np.float64).reshape(3, 4)\n"
              "print('numpy', np.__version__, a.sum(), (a @ a.T)[2, 2], np.linalg.det(np.array([[2.0, 1], [1, 3]])).round(6))\n"
              "print('fft', np.round(np.abs(np.fft.fft([1, 0, 0, 0])), 3).tolist())\n"
              "r = np.random.default_rng(1).standard_normal(100000); print('random', abs(r.mean()) < 0.02)\n",
              ["numpy 2.5.5 66.0 366.0 5.0", "fft [1.0, 1.0, 1.0, 1.0]", "random True"]),
    "pandas": ("import pandas as pd, numpy as np\n"
               "df = pd.DataFrame({'k': list('abcab'), 'v': np.arange(5.0)})\n"
               "g = df.groupby('k')['v'].sum(); print('pandas', pd.__version__, g.to_dict())\n"
               "t = pd.date_range('2026-12-01', periods=3, freq='D', tz='Europe/Berlin'); print('dates', t[-1].day, t.tz)\n"
               "import io; print('csv', pd.read_csv(io.StringIO('a,b\\n1,2\\n3,4')).b.sum())\n",
               ["pandas 3.1.2 {'a': 3.0, 'b': 5.0, 'c': 2.0}", "dates 3 Europe/Berlin", "csv 6"]),
    "matplotlib": ("import matplotlib; matplotlib.use('Agg')\n"
                   "import matplotlib.pyplot as plt, numpy as np, io\n"
                   "fig, ax = plt.subplots(); x = np.linspace(0, 6, 100); ax.plot(x, np.sin(x)); ax.set_title('ZDOS')\n"
                   "ax.contourf(*np.meshgrid(x, x), np.outer(np.sin(x), np.cos(x)), alpha=0.3)\n"
                   "b = io.BytesIO(); fig.savefig(b, format='png'); print('matplotlib', b.getvalue()[:4] == b'\\x89PNG', len(b.getvalue()) > 10000)\n"
                   "fig.savefig(r'D:\\PLOT.PNG')\n",
                   ["matplotlib True True"]),
    "fastapi": ("import threading, time, json, urllib.request, urllib.error, uvicorn, pydantic, pydantic_core\n"
                "from fastapi import FastAPI\nfrom pydantic import BaseModel, Field\n"
                "class Item(BaseModel):\n    name: str\n    price: float = Field(gt=0)\n"
                "app = FastAPI()\n"
                "@app.post('/items')\ndef add(item: Item): return {'name': item.name.upper(), 'total': item.price * 2}\n"
                "s = uvicorn.Server(uvicorn.Config(app, host='127.0.0.1', port=8083, log_level='warning'))\n"
                "threading.Thread(target=s.run, daemon=True).start()\n"
                "while not s.started: time.sleep(0.1)\n"
                "def post(d):\n"
                "    r = urllib.request.Request('http://127.0.0.1:8083/items', json.dumps(d).encode(), {'Content-Type': 'application/json'})\n"
                "    try:\n        return urllib.request.urlopen(r).status, json.loads(urllib.request.urlopen(r).read())\n"
                "    except urllib.error.HTTPError as e:\n        return e.code, json.loads(e.read())['detail'][0]['type']\n"
                "print('fastapi', post({'name': 'zdos', 'price': 2.5}))\nprint('invalid', post({'name': 'x', 'price': -1}))\n"
                "print('pydantic', pydantic.VERSION, pydantic_core._pydantic_core.__file__.endswith('.zdl'))\n"
                "try:\n    Item(name=1, price='a')\nexcept pydantic.ValidationError as e:\n    print('errors', e.error_count())\n"
                "s.should_exit = True\n",
                ["fastapi (200, {'name': 'ZDOS', 'total': 5.0})", "invalid (422, 'greater_than')", "pydantic 2.14.4 True",
                 "errors 2"]),
    "httpx": ("import asyncio, threading, httpx\n"
              "from http.server import HTTPServer, BaseHTTPRequestHandler\n"
              "class H(BaseHTTPRequestHandler):\n"
              "    def do_GET(self):\n"
              "        self.send_response(200); self.end_headers(); self.wfile.write(b'httpx ' + self.path.encode())\n"
              "    def log_message(self, *a): pass\n"
              "srv = HTTPServer(('127.0.0.1', 8084), H); threading.Thread(target=srv.serve_forever, daemon=True).start()\n"
              "print(httpx.get('http://127.0.0.1:8084/sync').text)\n"
              "async def main():\n"
              "    async with httpx.AsyncClient() as c: print((await c.get('http://127.0.0.1:8084/async')).text)\n"
              "asyncio.run(main())\n"
              "r = httpx.get('https://pypi.org/simple/httpx/', timeout=60); print('https', r.status_code, r.http_version)\n",
              ["httpx /sync", "httpx /async", "https 200"]),
    "requests": ("import requests, bs4\n"
                 "r = requests.get('https://pypi.org/simple/requests/', timeout=60)\n"
                 "soup = bs4.BeautifulSoup(r.text, 'html.parser')\n"
                 "print('requests', r.status_code, len(soup.find_all('a')) > 10, soup.select_one('h1') is not None)\n",
                 ["requests 200 True True"]),
    "flask": ("from flask import Flask, render_template_string, request\nimport jinja2\n"
              "app = Flask(__name__)\n"
              "@app.route('/hi')\ndef hi(): return render_template_string('{{ n|upper }} {{ xs|join(\\',\\') }}', n=request.args['n'], xs=[1, 2])\n"
              "r = app.test_client().get('/hi?n=zdos'); print('flask', r.status_code, r.data.decode())\n"
              "print('jinja', jinja2.Template('{% for i in r %}{{ i }}{% endfor %}').render(r=range(3)))\n",
              ["flask 200 ZDOS 1,2", "jinja 012"]),
    "everyday": ("import io, rich.console, pygments, pygments.lexers, pygments.formatters, tqdm, dotenv, jwt, openpyxl, six, pytz, datetime\n"
                 "c = rich.console.Console(file=io.StringIO(), width=40); c.print('[bold]ZDOS[/bold]', {'a': 1}); print('rich', 'ZDOS' in c.file.getvalue())\n"
                 "print('pygments', '<span' in pygments.highlight('x = 1', pygments.lexers.PythonLexer(), pygments.formatters.HtmlFormatter()))\n"
                 "b = io.StringIO(); print('tqdm', sum(tqdm.tqdm(range(100), file=b)), '100%' in b.getvalue())\n"
                 "print('dotenv', dotenv.dotenv_values(stream=io.StringIO('A=1\\nB=two')))\n"
                 "print('jwt', jwt.decode(jwt.encode({'u': 'zdos'}, 'k' * 32, algorithm='HS256'), 'k' * 32, algorithms=['HS256']))\n"
                 "wb = openpyxl.Workbook(); wb.active['A1'] = 42; f = io.BytesIO(); wb.save(f); f.seek(0)\n"
                 "print('openpyxl', openpyxl.load_workbook(f).active['A1'].value)\n"
                 "print('pytz', datetime.datetime(2026, 7, 1, 12, tzinfo=datetime.timezone.utc).astimezone(pytz.timezone('Asia/Tokyo')).hour, six.PY3)\n",
                 ["rich True", "pygments True", "tqdm 4950 True", "dotenv OrderedDict({'A': '1', 'B': 'two'})", "jwt {'u': 'zdos'}",
                  "openpyxl 42", "pytz 21 True"]),
    "pytest": ("import os, pytest, tempfile\n"
               "d = tempfile.mkdtemp(); p = os.path.join(d, 'test_z.py')\n"
               "open(p, 'w').write('import pytest\\ndef test_ok(): assert 2 + 2 == 4\\n@pytest.mark.parametrize(\\'x\\', [1, 2, 3])\\ndef test_p(x): assert x > 0\\n')\n"
               "print('pytest exit', int(pytest.main(['-q', '-p', 'no:cacheprovider', p])))\n",
               ["4 passed", "pytest exit 0"]),
    "boto3": ("import boto3, datetime\nfrom botocore.stub import Stubber\n"
              "s3 = boto3.client('s3', region_name='eu-central-1', aws_access_key_id='AKIDZDOS', aws_secret_access_key='secret')\n"
              "url = s3.generate_presigned_url('get_object', Params={'Bucket': 'b', 'Key': 'k'}, ExpiresIn=60)\n"
              "print('presigned', 'X-Amz-Signature=' in url)\n"
              "st = Stubber(s3); st.add_response('list_buckets', {'Buckets': [{'Name': 'zdos', 'CreationDate': datetime.datetime(2026, 1, 1)}]})\n"
              "with st: print('buckets', [b['Name'] for b in s3.list_buckets()['Buckets']])\n",
              ["presigned True", "buckets ['zdos']"]),
    "orjson": ("import orjson, datetime, numpy\n"
               "d = {'t': datetime.datetime(2026, 12, 23, 10, 0), 'a': numpy.arange(3), 'u': 'zdös'}\n"
               "b = orjson.dumps(d, option=orjson.OPT_SERIALIZE_NUMPY); print('orjson', b.decode())\n"
               "print('loads', orjson.loads(b)['a'], orjson.orjson.__file__.endswith('.zdl'))\n",
               ['orjson {"t":"2026-12-23T10:00:00","a":[0,1,2],"u":"zdös"}', "loads [0, 1, 2] True"]),
    "multiprocessing": ("import multiprocessing as mp, os, concurrent.futures as cf\n"
                        "def sq(x): return x * x, os.getpid()\n"
                        "def worker(q, lock, n):\n    with lock: q.put((n, os.getpid()))\n"
                        "if __name__ == '__main__':\n"
                        "    print('method', mp.get_start_method())\n"
                        "    with cf.ProcessPoolExecutor(2) as ex: r = list(ex.map(sq, range(10)))\n"
                        "    print('pool', sum(v for v, _ in r), os.getpid() not in {p for _, p in r})\n"
                        "    q = mp.Queue(); lock = mp.Lock()\n"
                        "    ps = [mp.Process(target=worker, args=(q, lock, i)) for i in range(3)]\n"
                        "    for p in ps: p.start()\n"
                        "    got = sorted(q.get(timeout=60)[0] for _ in ps)\n"
                        "    for p in ps: p.join(60)\n"
                        "    print('processes', got, [p.exitcode for p in ps])\n"
                        "    with mp.Pool(2) as pool: print('mp.Pool', pool.map(abs, [-1, -2, 3]))\n",
                        ["method spawn", "pool 285 True", "processes [0, 1, 2] [0, 0, 0]", "mp.Pool [1, 2, 3]"]),
    "uvicorn-workers": ("import concurrent.futures, os, subprocess, sys, time, urllib.request\n"
                        "open(r'D:\\zapp.py', 'w').write(\"import os, time\\nasync def app(scope, receive, send):\\n\"\n"
                        "    \"    if scope['type'] != 'http': return\\n    time.sleep(0.3)\\n\"\n"
                        "    \"    await send({'type': 'http.response.start', 'status': 200, 'headers': []})\\n\"\n"
                        "    \"    await send({'type': 'http.response.body', 'body': str(os.getpid()).encode()})\\n\")\n"
                        "p = subprocess.Popen([sys.executable, '-m', 'uvicorn', 'zapp:app', '--workers', '2', '--port', '8085', "
                        "'--log-level', 'warning'], cwd='D:\\\\')\n"
                        "def get(_):\n"
                        "    for i in range(240):\n"
                        "        try:\n            return urllib.request.urlopen('http://127.0.0.1:8085/', timeout=30).read().decode()\n"
                        "        except OSError:\n            time.sleep(0.5)\n"
                        "with concurrent.futures.ThreadPoolExecutor(8) as ex: pids = set(ex.map(get, range(16)))\n"
                        "print('workers', len(pids - {None}))\n"
                        "p.terminate(); p.wait(60); print('stopped', p.returncode is not None)\n",
                        ["workers 2", "stopped True"]),
    "importcase": ("import os, subprocess, sys\n"
                   "open(r'D:\\UPMOD.PY', 'w').write('X = 42\\n')\nsys.path.insert(0, 'D:\\\\')\n"
                   "import importlib, importlib._bootstrap_external as be; importlib.invalidate_caches()\n"
                   "print('platforms', 'zdos' in be._CASE_INSENSITIVE_PLATFORMS)\n"
                   "import UPMOD; print('upper', UPMOD.X)\n"
                   "r = subprocess.run([sys.executable, '-c', 'import sys; sys.path.insert(0, \"D:\\\\\\\\\"); import upmod; print(\"caseok\", upmod.X)'], "
                   "env=dict(os.environ, PYTHONCASEOK='1'), capture_output=True, text=True); print(r.stdout.strip() or r.stderr[-200:])\n",
                   ["platforms True", "upper 42", "caseok 42"]),
    "pyserial": ("import serial\n"
                 "s = serial.Serial('COM2', 115200, timeout=10); s.reset_input_buffer(); s.write(b'ping\\n')\n"
                 "print('pyserial', s.readline().decode().strip()); s.close()\n", ["pyserial PING"], "com2"),
}
# What pip installs for a test, when more than its project:
PIP = {"psycopg-c": "psycopg psycopg-c", "aiohttp": "aiohttp", "msgpack": "msgpack simplejson ujson pyyaml ruamel.yaml",
       "zstandard": "zstandard lz4 brotli xxhash charset_normalizer wrapt coverage",
       "redis": "hiredis redis motor pymongo", "mongo": "pymongo motor dnspython", "uvicorn": "uvicorn httptools websockets",
       "matplotlib": "matplotlib contourpy kiwisolver", "fastapi": "fastapi uvicorn pydantic pydantic-core",
       "requests": "requests beautifulsoup4",
       "everyday": "rich pygments tqdm python-dotenv pyjwt openpyxl six pytz",
       "multiprocessing": "pip", "uvicorn-workers": "uvicorn",
       "importcase": "pip"}
PG_START = [
    ("initdb", rf"initdb.app -D {L}:\PGDATA -U postgres -A trust -E UTF8 --no-locale", 900, ["Success"]),
    ("pg_ctl start", rf"pg_ctl.app -D {L}:\PGDATA -l {L}:\PG.LOG -w -t 300 start", 400, ["server started"]),
]


def answer(path):
    # The other end of COM2: each line back in capitals:
    for _ in range(100):
        try:
            c = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            c.connect(path)
            break
        except OSError:
            time.sleep(0.2)
    else:
        return
    buf = b""
    while True:
        data = c.recv(256)
        if not data:
            return
        buf += data
        while b"\n" in buf:
            line, buf = buf.split(b"\n", 1)
            if line.startswith(b"ping"):  # (not what the firmware wrote there)
                c.sendall(line.upper() + b"\n")


def main():
    wanted = [a.lower() for a in sys.argv[1:]] or list(TESTS)
    os.makedirs(OUT, exist_ok=True)
    disk = os.path.join(OUT, "pydisk.img")
    with open(disk, "wb") as f:
        f.truncate(512 << 20)
    subprocess.run(["mkfs.fat", "-F", "32", "-n", "PYDISK", disk], check=True, stdout=subprocess.DEVNULL)
    subprocess.run(["mmd", "-i", disk, "::/WHEELS"], check=True)
    for whl in glob.glob(os.path.join(WHEELS, "*.whl")):
        subprocess.run(["mcopy", "-o", "-i", disk, whl, "::/WHEELS/" + os.path.basename(whl)], check=True)
    # pyserial: COM2, which the QEMU ARM64 and RISC-V machines lack
    # (they have one serial port):
    if "pyserial" in wanted and common.ARCH in ("arm64", "riscv64"):
        wanted.remove("pyserial")
        print("skip pyserial: no COM2 on this machine")
    # MongoDB: the MONGO_URI server, the URI in a file on the test disk only:
    if "mongo" in wanted:
        if not os.environ.get("MONGO_URI"):
            wanted.remove("mongo")
            print("skip mongo: no MONGO_URI")
        else:
            uri = os.path.join(OUT, "MONGO.URI")
            with open(uri, "w") as f:
                f.write(os.environ["MONGO_URI"])
            subprocess.run(["mcopy", "-o", "-i", disk, uri, "::/MONGO.URI"], check=True)
            os.remove(uri)
    runs = []
    if any(TESTS[n][2:] == ("pg",) for n in wanted):
        runs += PG_START
    for name in wanted:
        script, want = TESTS[name][:2]
        path = os.path.join(OUT, f"T_{len(runs):02d}.PY")
        with open(path, "w") as f:
            # D: in the scripts: the test disk (BIOS: E:):
            f.write(script.replace("D:\\", f"{L}:\\") + "\n")
        subprocess.run(["mcopy", "-o", "-i", disk, path, "::/" + os.path.basename(path)], check=True)
        # (in the image already: ports/coding/python-packages):
        runs.append((f"pip install {name}", rf"pip install --no-index --find-links {L}:\WHEELS {PIP.get(name, name)}",
                     600, ["Successfully installed|Requirement already satisfied"]))
        runs.append((name, rf"python.app {L}:\{os.path.basename(path)}", 300, want))
    sock, ser = os.path.join(OUT, "monitor"), os.path.join(OUT, "serial")
    for s in (sock, ser):
        if os.path.exists(s):
            os.remove(s)
    args = common.machine_args(sock, disk, OUT)
    args[args.index("-m") + 1] = "1G"
    # the network (QEMU NAT), for the MongoDB server:
    k = args.index("-net")
    args[k:k + 2] = ["-netdev", "user,id=n0", "-device", "e1000,netdev=n0"]
    args += ["-serial", f"unix:{ser},server,nowait"]
    # COM2 for pyserial: a line in, the same in capitals back:
    ser2 = os.path.join(OUT, "com2")
    if any(TESTS[n][2:] == ("com2",) for n in wanted):
        if os.path.exists(ser2):
            os.remove(ser2)
        args += ["-serial", f"unix:{ser2},server,nowait"]
    vm = subprocess.Popen(args, cwd=OUT, stdout=subprocess.DEVNULL, stderr=open(os.path.join(OUT, "qemu.err"), "w"))
    passed = 0
    if any(TESTS[n][2:] == ("com2",) for n in wanted):
        threading.Thread(target=answer, args=(ser2,), daemon=True).start()
    try:
        con = common.Console(ser, os.path.join(OUT, "serial.log"))
        if not con.wait_prompt(0, 180 * SLOW):
            raise SystemExit("no prompt: " + con.text()[-2000:])
        time.sleep(5)  # DHCP
        con.run(f"{L}:", timeout=30)
        for name, cmd, limit, want in runs:
            start = time.time()
            out, rc = con.run(cmd, timeout=limit * SLOW)
            missing = [w for w in want if not any(a in out for a in w.split("|"))]
            ok = rc == 0 and not missing
            passed += ok
            print(f"{'ok  ' if ok else 'FAIL'} {name} ({time.time() - start:.0f} s, exit {rc})", flush=True)
            if not ok:
                print("     " + "\n     ".join(out.strip().splitlines()[-12:]))
            if rc is None:
                break
    finally:
        vm.kill()
        vm.wait()
        os.remove(disk)  # (MONGO.URI)
    print(f"{passed} of {len(runs)} passed; serial log: {os.path.relpath(os.path.join(OUT, 'serial.log'), common.ROOT)}")
    sys.exit(0 if passed == len(runs) else 1)


main()
