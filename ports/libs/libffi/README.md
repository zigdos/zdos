# libffi

libffi 3.8.2 as `libffi.a` for other ports (CPython's `ctypes`), in `build/sdk-ports` (`-lffi`). Its headers differ by CPU: `ffi.h` and `ffitarget.h` are in `build/sdk-ports/include/<arch>`, which `zdos-cc` searches first.

```sh
ports/libs/libffi/build.sh             # all CPUs
ports/libs/libffi/build.sh x86_64      # one or more: x86, x86_64, arm64, riscv64
```

Sources: a libffi release (with `configure`), unpacked unchanged into `$ZDOS_PORTS_SRC/libffi` (`../libffi` when that variable is unset; `LIBFFI_SRC=...`). Objects: `build/libffi/<arch>/`.

- Its `configure`, with `zdos-cc` as a Linux compiler: the System V calling conventions of x86 and x86_64 and AArch64's, as ZDOS's C code uses them, and the Windows x64 one.
- Closures (callbacks into C) are code written into `mmap` memory, so they need memory that is writable and executable: not with `RW_NX=true`.
