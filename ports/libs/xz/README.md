# XZ Utils

XZ Utils 5.8.4's liblzma as `liblzma.a` for other ports (CPython's `lzma`), with `lzma.h` and `lzma/`, in `build/sdk-ports` (`-llzma`).

```sh
ports/libs/xz/build.sh             # all CPUs
ports/libs/xz/build.sh x86_64      # one or more: x86, x86_64, arm64, riscv64
```

Sources: an XZ Utils release (with `configure`), unpacked unchanged into `$ZDOS_PORTS_SRC/xz` (`../xz` when that variable is unset; `XZ_SRC=...`). Objects: `build/xz/<arch>/`.

- Its `configure`, with `zdos-cc` as a Linux compiler: the library only, one thread, no assembly. `xz` and the other programs aren't built.
