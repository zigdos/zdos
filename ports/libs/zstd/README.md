# Zstandard

Zstandard 1.6.0's library as `libzstd.a` for other ports (CPython's `compression.zstd`), with `zstd.h`, `zstd_errors.h` and `zdict.h`, in `build/sdk-ports` (`-lzstd`).

```sh
ports/libs/zstd/build.sh             # all CPUs
ports/libs/zstd/build.sh x86_64      # one or more: x86, x86_64, arm64, riscv64
```

Sources: Zstandard's release, unpacked unchanged into `$ZDOS_PORTS_SRC/zstd` (`../zstd` when that variable is unset; `ZSTD_SRC=...`). Objects: `build/zstd/<arch>/`.

- `lib/common`, `compress`, `decompress` and `dictBuilder`: compression, decompression and dictionaries.
- One thread (no `ZSTD_MULTITHREAD`: `nbWorkers` stays 0), no assembly (`ZSTD_DISABLE_ASM`), no formats before 0.8, no tracing (weak symbols).
