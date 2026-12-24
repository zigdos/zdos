# Python packages for ZDOS

Packages with compiled parts, and the pure ones they need, installed in `C:\LIBS\PYTHON\lib\python3.14\site-packages`: their modules are ZDOS libraries (`.zdl`, [Python](../python/README.md#modules-as-libraries)). `build.sh` lists them with their versions.

```sh
ports/coding/python-packages/build.sh           # all CPUs
ports/coding/python-packages/build.sh x86_64    # one or more: x86, x86_64, arm64, riscv64
zig build                                       # puts them onto drive C:
```

Needs `ports/coding/python/build.sh` for the CPU first, and for its packages `ports/databases/postgres` (libpq: psycopg-c, psycopg2) and, for Rust ones (pydantic-core, orjson), rustup nightly with `rust-src` and the musl target of the CPU ([SDK](../../../sdk/README.md#rust)).

Sources: in `$ZDOS_PORTS_SRC/python-packages`, fetched from PyPI when missing: sdists, pure packages as wheels.

## How it is made

- Each sdist is unpacked into `build/python-packages/src`, gets `patches/<project>.patch` if there is one, and goes through `ports/coding/python/wheel.sh`; the wheels are kept in `build/python/wheels/<CPU>`, so a package is built again only when its wheel is gone.
- The wheels are unpacked into `build/python-packages/<CPU>/site-packages` with `.pyc` files and copied to the editions' `LIBS_3RD\PYTHON`, their license files with them (in `*.dist-info`; `docs/COPYING/PYTHON-PACKAGES` has the notices the wheels lack); `zdos-packages.txt` there lists what to take away on the next run.
- Flags for single packages are in `build.sh` (`flags`):
  - psycopg-c, psycopg2: libpq through a `pg_config` that answers with `build/sdk-ports`, and `-lpgcommon_shlib -lpgport_shlib`.
  - asyncpg: `endian.h` for its byte order.
  - xxhash, numpy: on x86_64 AVX2 picked at run time (ZDOS leaves AVX-512 off); on x86 (BIOS edition CPUs) xxhash up to SSE2, numpy without SIMD; numpy without BLAS, its own LAPACK.
  - Pillow: libjpeg, zlib, and FreeType of ZDOS, not those of the build computer.
  - matplotlib: the ZDOS FreeType (`freetype2.pc`), without LTO.
- `patches/psycopg-c.patch`: ZDOS in its byte order header.
- `patches/orjson.patch`: its build script asks about the target CPU, not the build machine (no x86 SIMD on ARM64 and RISC-V).

## Limits

- PyYAML without libyaml (its pure parser); Pillow without WebP, TIFF, and color management; matplotlib draws with Agg and Tk.
- Not there: scipy (Fortran), cryptography (OpenSSL), lxml (libxml2), and psutil.

## Tests

`tests/ports/python-tests.py [PACKAGE...]`.
