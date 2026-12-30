# PostgreSQL

`PostgreSQL` 16 for ZDOS: the server `postgres.app` and the programs that come with it (`initdb`, `pg_ctl`, `psql`, `pg_dump`, `pg_restore`, `pgbench` and the rest) in `C:\APPS`, PostgreSQL's files in `C:\PROGRAMS\PostgreSQL`, the service `POSTGRES` (off until enabled in Settings' Services; its data in `C:\DATA\PGSQL`), and `libpq` with its headers in `sdk-ports` for programs that connect.

```sh
ports/databases/postgres/build.sh             # all CPUs
ports/databases/postgres/build.sh x86_64      # one or more: x86, x86_64, arm64, riscv64
zig build                                     # puts them onto drive C:
```

```
initdb -D C:\DATA\PGSQL -U postgres -A trust
pg_ctl -D C:\DATA\PGSQL -l C:\DATA\PGSQL.LOG start
psql -h localhost -U postgres
```

Sources: PostgreSQL 16.16 in `$ZDOS_PORTS_SRC/postgres` (`../postgres` when that variable is unset; `PG_SRC=...`), only read. The build computer needs `llvm-nm` (`NM=...`), `zic` and Python 3.

## How it is made

- `build.sh` copies the sources into `build/postgres/src`, applies `postgres-zdos.patch`, adds `files/`, and runs PostgreSQL's `configure` in `build/postgres/<arch>/` for the host `x86_64-pc-zdos` (`i686-pc-zdos`, `aarch64-unknown-zdos`, `riscv64-unknown-zdos`) with `zdos-cc`: no readline, OpenSSL, ICU, compression libraries or NLS. Programs in `/APPS`, the rest under `/PROGRAMS/PostgreSQL`; PostgreSQL finds its files from where its programs are.
- x86 (the BIOS edition): with `-msse2 -mfpmath=sse`, as clang's 32-bit code needs SSE2 for PostgreSQL's floats: a Pentium 4 or newer.
- The time zones are compiled by the build computer's `zic`.
- `builtin.py` lists the modules' functions for `zdos_builtin.c` (below), and `postgres` is linked again with them.
- `files/`: the template, port header and makefile for ZDOS (`src/template/zdos`, `src/include/port/zdos.h`, `src/makefiles/Makefile.zdos`), `zdos_shmem.c` and `zdos_modules.c` (below).
- `postgres-zdos.patch`:
  - `config/config.sub`, `configure.ac`, `configure`: ZDOS as a host (`zdos`), its shared memory.
  - `src/backend/postmaster/postmaster.c`: children started with `posix_spawn`; the client socket and the pipes handed over (below).
  - `src/bin/pg_ctl/pg_ctl.c`: the server started with `posix_spawn`, its output appended to the log.
  - `src/backend/storage/ipc/dsm_impl.c`, `dsm_impl.h`, `src/bin/initdb/initdb.c`: the `zdos` dynamic shared memory (below).
  - `src/backend/utils/fmgr/dfmgr.c`, `src/Makefile.shlib`: modules linked into `postgres` (below).
  - `src/include/port.h`, `src/port/path.c`, `src/port/pgmkdirp.c`, `src/common/exec.c`: paths as on Windows (`C:\DATA`, `\` and `/`, `;` in `PATH`), `.app` as the programs' suffix.
  - `src/port/pg_strong_random.c`: random bytes from `getrandom`.
  - `src/include/storage/pmsignal.h`: no parent death signal; the pipe tells.
  - `src/backend/main/main.c`, `initdb.c`, `pg_ctl.c`, `pg_resetwal.c`, `pg_rewind.c`: they run as root (the console, services).
  - `src/backend/utils/init/miscinit.c`: no check of the data folder's modes (FAT has none).
  - `src/backend/utils/misc/guc_tables.c`, `src/backend/storage/file/fd.c`: `max_files_per_process` 128, within the handles ZDOS gives a program.

## No fork

ZDOS has no `fork`. The postmaster starts each child (a session, the checkpointer, autovacuum ...) as a new `postgres` with `EXEC_BACKEND`, as on Windows: what the child needs is written to a file in `pgsql_tmp`, which it reads. Nothing is inherited on ZDOS, so the client's socket, the read end of the pipe whose end of file tells of the postmaster's end, and the log collector's pipe go over as tokens (`zdos_fd_share`), which the child claims (`zdos_fd_claim`).

## Memory

One address space: the shared memory is the postmaster's own (`zdos_shmem.c`), and its children use it where it is. Dynamic shared memory comes from `min_dynamic_shared_memory` in it (initdb writes 32 MB); only the postmaster makes other segments (`dynamic_shared_memory_type = zdos`), as memory goes when the program that took it ends. Semaphores are unnamed POSIX ones in the shared memory.

## Modules

No libraries are loaded: PL/pgSQL, the encoding conversions, the snowball stemmers, `pgoutput` and `libpqwalreceiver` are linked into `postgres`, found by name in a table (`zdos_modules.c`, the build's `zdos_builtin.c`). `CREATE EXTENSION` of anything else fails; there is no `contrib`.

## Limits

- **Sockets:** TCP (`listen_addresses`, `localhost` by default) and the Unix-domain socket `/tmp/.s.PGSQL.5432` (in the `TEMP` folder), which `psql` and the other programs use without `-h`; no peer authentication.
- **No SSL, Kerberos or LDAP:** passwords (`scram-sha-256`, `md5`) or `trust`.
- **Locales:** `C` only (`--no-locale`); `UTF8` and the other encodings work.

## Service

`POSTGRES=true -c -D C:\DATA\PGSQL -c logging_collector=on` in `\CONF\SERVICES.CFG` (the port's line has `false`). The data folder is made once first: `initdb -D C:\DATA\PGSQL -U postgres`. A service's output is dropped, so its log goes to `C:\DATA\PGSQL\log`.

## Tests

`tests/ports/postgres-tests.py [EDITION]`: initdb, SQL, PL/pgSQL, pg_dump, pgbench with 4 clients, recovery after an immediate stop.
