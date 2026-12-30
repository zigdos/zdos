# dav1d

[dav1d](https://code.videolan.org/videolan/dav1d), the AV1 decoder, as `C:\LIBS\DAV1D.ZDL`. FFmpeg plays AV1 with it.

```sh
ports/media/dav1d/build.sh             # all CPUs
ports/media/dav1d/build.sh x86_64      # one or more
```

Sources: `$ZDOS_PORTS_SRC/dav1d` (`DAV1D_SRC=...`), copied to `build/dav1d/src`. The version for ZDOS is taken from `meson.build`.

- `dav1d-zdos.patch`: x86-64 assembly that kept data in the red zone below the stack pointer, where ZDOS interrupts write, gets stack space instead. `build.sh` stops if another such piece appears.
- No Meson: `build.sh` compiles the files `src/meson.build` lists, with a `config.h` of its own.
- x86-64: SSE and AVX2 assembly (`nasm` needed), picked at run time. ARM64: NEON. x86 and RISC-V: C.
- 8, 10, and 12 bits a sample. As many threads as the CPU has cores.
- `exports.def` only grows at its end.

In a program: `#include <dav1d/dav1d.h>`, `zdos-cc prog.c -ldav1d -o PROG.APP`.
