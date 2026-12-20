# bzip2

bzip2 1.0.8's library as `libbz2.a` for other ports (CPython's `bz2`), with `bzlib.h`, in `build/sdk-ports` (`-lbz2`).

```sh
ports/libs/bzip2/build.sh             # all CPUs
ports/libs/bzip2/build.sh x86_64      # one or more: x86, x86_64, arm64, riscv64
```

Sources: bzip2's release, unpacked unchanged into `$ZDOS_PORTS_SRC/bzip2` (`../bzip2` when that variable is unset; `BZIP2_SRC=...`). Objects: `build/bzip2/<arch>/`.

- The library's seven C files, as its `Makefile` compiles them; no `bzip2` program.
