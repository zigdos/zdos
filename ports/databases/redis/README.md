# Redis

`Redis` 7.2 for ZDOS: the server `REDIS.APP` (also Sentinel, with `--sentinel`), the client `REDISCLI.APP` (redis-cli) and `REDISBNC.APP` (redis-benchmark), a configuration for ZDOS, `C:\CONF\REDIS\REDIS.CFG`, and the service `REDIS` (off until enabled in Settings' Services; its data in `C:\DATA\REDIS`).

```sh
ports/databases/redis/build.sh             # all CPUs
ports/databases/redis/build.sh x86_64      # one or more: x86, x86_64, arm64, riscv64
zig build                                  # puts them onto drive C:
```

```
REDIS C:\CONF\REDIS\REDIS.CFG
REDISCLI
```

Sources: Redis 7.2.17 in `$ZDOS_PORTS_SRC/redis` (`../redis` when that variable is unset; `REDIS_SRC=...`), only read. The version for ZDOS is taken from `src/version.h`.

## How it is made

- `build.sh` copies the sources into `build/redis/<arch>/` (without `tests/` and jemalloc), applies `redis-zdos.patch` and runs Redis's own Makefiles with `zdos-cc`: `MALLOC=libc`, `BUILD_TLS=no`, `USE_SYSTEMD=no`, `uname_S=ZDOS` (none of the Linux or BSD settings), `-O2` without LTO.
- The event loop is the kqueue one (`ae_kqueue.c`) on the C library's kqueue.
- `redis-zdos.patch`:
  - `config.h`: kqueue on ZDOS.
  - `server.c`, `rdb.c`, `aof.c`, `config.c`, `replication.c`: what needs a child process is refused (below); no save points compiled in, `auto-aof-rewrite-percentage` 0.
  - `server.c`: `daemonize yes` keeps the server in the foreground.
  - `util.c`: `C:\DATA` as an absolute path; random seeds from `arc4random_buf`.
  - `zmalloc.c`: the memory size from `sysconf`.
  - `debug.c`: the crash report without the sender's user ID.
  - `release.c`: the version for ZDOS.

## No fork

ZDOS has no `fork`. Redis saves in the background, rewrites the AOF and sends a full copy to a replica from a child process, so these answer `background saving needs fork, not on ZDOS`:

- `BGSAVE`, `BGREWRITEAOF`.
- `save` points (`save 60 1000`): only `save ""`. `auto-aof-rewrite-percentage` other than 0.
- `CONFIG SET appendonly yes` while it is off.
- `SYNC` and `PSYNC` needing a full sync: replicas of a ZDOS server get only partial syncs, `redis-cli --rdb` gets nothing.
- `SCRIPT DEBUG yes` (forked debugging); `SCRIPT DEBUG sync` works.

What works without fork:

- `SAVE`, `SHUTDOWN SAVE` and `DEBUG RELOAD` write the RDB file in the foreground, the server waiting. Without save points `SHUTDOWN` and Ctrl+C don't save.
- `appendonly yes` in the configuration: the AOF is appended to and loaded at the start.
- Loading `DUMP.RDB` and the AOF at the start.
- A ZDOS server as a replica of another one, with `appendonly no` (with the AOF on, a replica turns it on again after a sync, which needs a rewrite).

## Limits

- **Sockets:** IPv4 only; `bind` addresses with `:` and `unixsocket` fail. 128 files and sockets per program, so at most 96 clients.
- **Modules:** none (`MODULE LOAD` fails: no `dlopen` of files).
- **Sentinel and cluster:** built in, not tried. A cluster node can't get a full sync for a new replica.
- **Linux only:** memory figures from `/proc`, transparent huge pages, `--check-system`, the OOM score: not there. `used_memory_rss` is Redis's own count.
- **redis-cli:** no history file without `HOME`.

## Paths

`dir C:/DATA/REDIS` in `REDIS.CFG`: `DUMP.RDB` and `appendonlydir` go there, and the log `REDIS.LOG` (`logfile ""`: the console, which a service has none of). As a service (`REDIS=true -c C:\CONF\REDIS\REDIS.CFG` in `\CONF\SERVICES.CFG`, from the port's `CONF_3RD`) a stop saves `DUMP.RDB` first (`shutdown-on-sigterm save`).
