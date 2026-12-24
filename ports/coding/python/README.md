# CPython for ZDOS

`CPython` 3.14 as `PYTHON.ZDL` in `C:\LIBS` and a small `python.app`, CPython's UNIX build on the SDK's C library, with its standard library in `C:\LIBS\PYTHON`. Its own extension modules are built into `PYTHON.ZDL`; others are libraries of their own (`.zdl`, see [Modules as libraries](#modules-as-libraries)), made into wheels by `wheel.sh`.

```sh
ports/coding/python/build.sh             # all CPUs
ports/coding/python/build.sh x86_64      # one or more: x86, x86_64, arm64, riscv64
zig build                                # puts them onto drive C:
```

Sources: CPython 3.14.10 in `$ZDOS_PORTS_SRC/python` (`../python` when that variable is unset; `PYTHON_SRC=...`), only read. The version for ZDOS is taken from `Include/patchlevel.h` (`zdos/zdos_python.c`).

## How it is made

- `build.sh` copies the sources into `build/python/src`, applies `python-zdos.patch` and adds `zdos/`.
- CPython's cross build needs a Python of the same version on the build computer. `build.sh` builds one from the same copy into `build/python/host` once, with the computer's own compiler.
- CPython's `configure` runs in `build/python/<arch>/` for the host `x86_64-pc-zdos`, `aarch64-unknown-zdos`, `riscv64-unknown-zdos`, or `i686-pc-zdos`, with `zdos-cc --zdl` as compiler, `MODULE_BUILDTYPE=static`, `--disable-shared`, `--without-ensurepip` (`build.sh` unpacks pip's wheel instead), no IPv6, no mimalloc, and no system time zone folders. `config.site` has the answers configure can't find out when cross-compiling.
- `make` builds `libpython3.14.a`; `build.sh` links it with the libraries its modules take into `PYTHON.ZDL`, whose export table is `zdos/python.def` (functions `X(...)`, data `D(...)`, only ever growing; `zdos/pyexports.py` adds new names at its end, and writes `zdos_pydata.h`). `python.app` (`zdos/python_app.c`) calls `Py_BytesMain` in it.
- For modules built elsewhere `build.sh` installs into `build/sdk-ports`: the headers with this CPU's `pyconfig.h` and `zdos_pydata.h` (`include/<arch>/python3.14`), the import stubs (`libpython3.14.a`), and data cells (`libpython3.14-cells.a`).
- HACL*, the hash functions: x86 (BIOS edition) without its SSE and AVX2 parts, as its CPUs may have none; x86_64 with AVX2 where the processor has it.
- `python-zdos.patch`:
  - `config.sub`, `configure.ac`, `configure`: ZDOS as a host. `sys.platform` is `zdos`; modules end in `.cpython-314-x86_64-zdos.zdl` (`SOABI`).
  - `Include/Python.h`: module code reaches the data of `PYTHON.ZDL` through pointers (`zdos_pydata.h`), see [Modules as libraries](#modules-as-libraries).
  - `Python/dynload_zdos.c`, `Makefile.pre.in`: modules loaded with `dlopen`.
  - `Lib/sysconfig/__init__.py`: the platform `zdos-x86_64`, wheels' `zdos_x86_64`; with `Lib/site.py`, user packages as on Windows (`site.py` also finds the library in the Unix layout).
  - `Lib/multiprocessing`: the spawn start method on ZDOS (`popen_spawn_zdos.py`), see [Processes](#processes); `Modules/_multiprocessing/semaphore.c`: a child takes the parent semaphore by its address.
  - `pyconfig.h.in`: includes `zdos/zdos_python.h`.
  - `Include/pyport.h`: UTF-8 as the locale's encoding, as on Android.
  - `Programs/python.c`: the program's path in Python's form, for `sys.executable` and finding the library.
  - Paths as on Windows (see [Paths](#paths)): `Lib/os.py` (`os.path` is `ntpath`), `Lib/ntpath.py` (`C:\APPS`, `/dev/null`, `HOME`, `normcase` keeping case), `Lib/posixpath.py` (its own POSIX rules), `Lib/importlib/_bootstrap_external.py` (also suffixes in any case), `Lib/pathlib/__init__.py`, `Modules/getpath.py` and `getpath.c` (the library's place), `Python/fileutils.c` (drive letters in C), `Modules/posixmodule.c` (`os.scandir`'s paths).
  - `Lib/subprocess.py`: programs start with `posix_spawn`.
  - `Lib/ssl.py`: no `NotOpenSSLWarning` of urllib3 (pip, requests).
  - `Lib/hashlib.py`: `pbkdf2_hmac` without OpenSSL.
  - `Lib/ensurepip/__init__.py`: pip runs in the same Python, not as a child.
- `zdos/_ssl_mbedtls.c`: the `_ssl` module, and `zdos/_zdosmodule.c`, `_zdos` (`share(fd)`, `claim(token)`: descriptors handed to another program), built in through `Modules/Setup.local`.
- `zdos/zdos_python.h` (at the end of `pyconfig.h`): `getcwd` and `realpath` renamed to the wrappers in `zdos_python.c` (in `PYTHON.ZDL` only), `;` between the parts of `PYTHONPATH`, and 1 MiB stacks for threads.
- `zdos/zdos_python.c`: the wrappers, linked in through `LIBS`, and the version for ZDOS.

## Paths

ZDOS's own, as Python on Windows writes them: `C:\DOCS\X.PY`.

- `os.path` is `ntpath`, while `os.name` stays `posix`: drive letters, `\` as `os.sep`, `/` taken too (`os.altsep`). `\X.PY` is in the current drive's root.
- `os.getcwd()`, `os.path.realpath()`, `sys.executable`, `__file__`, `sys.path` and tracebacks give that form (`C:\APPS\python.app`).
- `pathlib.Path` is a `WindowsPath`; `PurePosixPath` keeps POSIX rules.
- `PATH` and `PYTHONPATH` lists are separated by `;`. `os.defpath` is `C:\APPS`, `os.devnull` `/dev/null`, `~` is `HOME`.
- Imports as on Windows: module suffixes in any case (`APP.PY` is module `APP`), names as written, unless `PYTHONCASEOK` is set.

The library is `C:\LIBS\PYTHON\lib\python3.14` (CPython's UNIX layout; the prefix is compiled in), with `.pyc` files made at build time. They are never checked against the `.py` files: after changing a library file, delete its `.pyc` in `__pycache__`.

## Built in

- **The core modules:** `posix`, `_io`, `_thread`, `_signal`, `time`, `errno`, `_socket`, `select` (`poll`, `epoll`, `select`), `mmap`, `fcntl`, `termios`, `resource`, `grp`, `pwd`, `syslog`, `faulthandler`.
- **Data and text:** `_json`, `_pickle`, `_struct`, `_csv`, `array`, `_datetime`, `_zoneinfo`, `_decimal` (CPython's own libmpdec), `math`, `cmath`, `_statistics`, `_random`, `unicodedata`, the CJK codecs.
- **Concurrency:** `_asyncio`, `_queue`, `_interpreters` (subinterpreters), `_multiprocessing`, `_posixshmem`.
- **Hashes:** `_md5`, `_sha1`, `_sha2`, `_sha3`, `_blake2`, `_hmac` (HACL*, built in).
- **XML:** `pyexpat` and `_elementtree` (CPython's own expat).
- **Libraries of other ports:** `zlib` (`C:\LIBS\ZLIB.ZDL`, `ports/libs/zlib`) and `_sqlite3` (`C:\LIBS\SQLITE.ZDL`, `ports/databases/sqlite`). `python.app` needs both.
- **Linked in from other ports:** `_ctypes` (libffi, `ports/libs/libffi`; callbacks need writable executable memory, not `RW_NX=true`), `_bz2` (`ports/libs/bzip2`), `_lzma` (`ports/libs/xz`), `_zstd` (`ports/libs/zstd`).
- **Tk:** `_tkinter` on Tcl/Tk 9.1 (`ports/libs/tcltk`, linked statically: Tk draws through the Win32 libraries, `--win32-libs`). `tkinter`, IDLE (`python -m idlelib`, a shortcut in the menu folder IDEs) and `turtle` are in the library.
- **TLS:** `_ssl`, written for this port on Mbed TLS 4 (`zdos/_ssl_mbedtls.c`, linked statically from `ports/libs/mbedtls`). See [TLS](#tls).

## Left out

- `_hashlib`: no OpenSSL; `hashlib` and `hmac` have the built-in hashes, `hashlib.pbkdf2_hmac` is the patch's, on `hmac`; no `hashlib.scrypt`.
- `readline`, `_curses`, `_curses_panel`: ZDOS has none of them. `input()` and the basic REPL edit lines with the C library's own line editor (cursor keys, history); the REPL is CPython's own (`_pyrepl`) on a terminal.
- `_dbm`, `_gdbm`, `_uuid`: no libraries for them (`dbm` has `dbm.sqlite3` and `dbm.dumb`; `uuid` works without).
- `_posixsubprocess`: needs `fork`; `subprocess` doesn't use it here.
- CPython's test modules.
- From the library: `test/`, `idlelib/idle_test/`, `tkinter/test/`.

## TLS

`ssl` and what uses it work: `https://` in `urllib.request` and `http.client`, asyncio (`ssl=`, `start_tls`), the TLS of `smtplib`, `imaplib`, `poplib`, `ftplib`, and pip.

- TLS 1.2 and 1.3, client and server, SNI, ALPN, certificates with RSA or ECDSA keys, client certificates, `MemoryBIO` and `SSLObject`.
- `create_default_context()` and `load_default_certs()` read `C:\CONF\CACERT.PEM` (`SSL_CERT_FILE` overrides it).
- `ssl.OPENSSL_VERSION` is `Mbed TLS 4.2.0`.
- `minimum_version` below `TLSv1_2` is kept, but connections use TLS 1.2 at least. `PROTOCOL_TLSv1` and `PROTOCOL_TLSv1_1` raise `ValueError`.
- `set_ciphers()` maps OpenSSL cipher strings onto the TLS 1.2 suites of Mbed TLS (names, `ECDHE`, `AESGCM`, `CHACHA20`, `!`); the order is that of Mbed TLS. TLS 1.3 suites are always on.
- Servers keep no sessions (no tickets, no cache): clients resume sessions only with other servers.
- A server with ALPN fails the handshake when the client offers none of its protocols.
- `sni_callback` runs only when the client sends a name; its return value can't choose the alert.
- `keylog_filename` writes the NSS key log without `EXPORTER_SECRET`.
- `capath` folders are read whole, at the first connection.
- One thread reading and one writing on a connection work; two reading at once don't.
- Not there: CRLs (`VERIFY_CRL_CHECK_*`), `VERIFY_X509_STRICT`, `_msg_callback`, post-handshake authentication, `tls-unique` (`get_channel_binding()` gives `None`), PSK callbacks, compression. `load_dh_params()` checks the file only.

## Modules as libraries

A module of its own (the C, C++, Cython, or Rust part of a package) is a library, `NAME.cpython-314-x86_64-zdos.zdl` beside its Python files, which `dlopen` loads and which imports `PYTHON.ZDL` ([ZDL.md](../../../docs/ZDL.md)).

- Its calls into Python go through the import stubs of `PYTHON.ZDL` (`-lpython3.14`). Python data (`PyExc_TypeError`, `_Py_NoneStruct`, the types) is reached through pointers: `Python.h` includes `zdos_pydata.h`, which writes each as `(*__imp_NAME)` before the headers declare them. Code that reaches data through its GOT (Rust's) takes data cells instead (`-lpython3.14-cells`).
- Built with `zdos-cc --zdl` (thread_local emulated), linked with `zdos-cc -shared --export-pyinit` (the export table names `PyInit_NAME`); both are in the configuration (`CCSHARED`, `LDSHARED`), so setuptools takes them.
- Wheels are tagged `cp314-cp314-zdos_x86_64` (`zdos_aarch64`, `zdos_riscv64`, `zdos_i686`).

`wheel.sh` builds them on the build computer:

```sh
ports/coding/python/wheel.sh psycopg-c==3.3.11        # from its sdist on PyPI
ports/coding/python/wheel.sh --arch=arm64 ./project   # a folder or an sdist
```

- With a Python of the same version on the build computer and the configuration of the ZDOS Python (`_PYTHON_SYSCONFIGDATA_NAME`, `_PYTHON_HOST_PLATFORM`); its headers, the sizes and the suffixes (`.zdl`, `.abi3.zdl`) are those of ZDOS.
- Each set of build requirements gets an environment of its own (`build/python/wheel-envs`), with what the build backend asks for besides.
- setuptools, Meson (meson-python: a cross file with `zdos-cc`), and maturin (Rust: `zdos-cargo --zdl`, the wheel put together from `[tool.maturin]`). `WHEEL_CFLAGS`, `WHEEL_LDFLAGS`, and `WHEEL_BUILD_ARGS` add flags for one package.
- pkg-config finds only `build/sdk-ports`' libraries.
- `ports/coding/python-packages` builds a set of them into the image.

## pip

```sh
pip install six             # from PyPI over HTTPS
```

- pip comes installed (ensurepip's wheel); `pip.cmd` in `C:\APPS` runs `python -m pip`.
- `C:\LIBS\PYTHON\pip.conf`: no warning for installing as root (ZDOS's user).
- pip installs into `C:\LIBS\PYTHON\lib\python3.14\site-packages` as root, other users into their own `Python\Python314\site-packages` (and `Scripts`) in `APPDATA` or `HOME`, as on Windows.
- Wheels of pure Python install everywhere, ZDOS wheels (`zdos_x86_64`) on ZDOS. Building from sources needs a compiler: `wheel.sh` on the build computer.

## Processes

- `os.fork` is missing, as on WASI.
- `multiprocessing` starts its children with spawn, as on Windows (`multiprocessing/popen_spawn_zdos.py`): a new `python.app` by `posix_spawn`; its pipe, and the descriptors and sockets in its arguments, reach it as `_zdos` tokens, which it claims. Locks and semaphores are the parent's, at the same address (one address space), so `Queue`, `Pool`, `ProcessPoolExecutor`, and uvicorn's `--workers` work. The `fork` and `forkserver` methods aren't there. `multiprocessing.shared_memory` shares nothing: its memory is a file in `TEMP`, read at `mmap`.
- `subprocess` starts programs with `posix_spawn`, or `posix_spawnp` for a name without a folder (ZDOS's search in `PATH`).
  - The child gets its standard streams, nothing else.
  - `cwd=` changes the current folder around the start.
  - `preexec_fn`, `pass_fds`, `user`, `group` and `umask` fail with `ENOTSUP`.
  - `shell=True` runs `SHELL` (`COMMAND.APP`) with `-c`.

## Limits

- Every program has a 1 MiB stack and the C library can't say where it is. CPython guesses its stack's end from that size, and threads get 1 MiB stacks too. Deep recursion in C code (big nested `repr`, `json` or `re`) raises `RecursionError` earlier than on Linux.
- No IPv6. `AF_UNIX` streams work, datagrams and `SCM_RIGHTS` don't (as in the C library).
- Locale "C" only; text and file names are UTF-8.
- Time zones: the `tzdata` package in `site-packages` (`$ZDOS_PORTS_SRC/tzdata-*.whl`, unpacked); `zoneinfo` takes it, as there is no system database.
