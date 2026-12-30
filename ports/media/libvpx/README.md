# libvpx

[libvpx](https://chromium.googlesource.com/webm/libvpx), the VP8 and VP9 encoder and decoder, as `C:\LIBS\VPX.ZDL`. FFmpeg encodes WebM video with it.

```sh
ports/media/libvpx/build.sh            # all CPUs
ports/media/libvpx/build.sh x86_64     # one or more
```

Sources: `$ZDOS_PORTS_SRC/libvpx` (`LIBVPX_SRC=...`), unchanged. The version for ZDOS is taken from `CHANGELOG`.

- Built with the `configure` and `make` of libvpx.
- x86-64: assembly up to AVX2 (`nasm` needed), picked at run time. ARM64: NEON. x86 and RISC-V: C.
- VP9 with 8, 10, and 12 bits a sample.
- `exports.def` only grows at its end. The data symbols (`vpx_codec_vp9_cx_algo` ...) are not exported: use the functions (`vpx_codec_vp9_cx()`).

In a program: `#include <vpx/vpx_encoder.h>`, `zdos-cc prog.c -lvpx -o PROG.APP`.
