# OpenAL Soft

OpenAL Soft, sound in 3D, as `C:\LIBS\OPENAL.ZDL`. Glest plays its sound and music with it.

```sh
ports/media/openal/build.sh            # all CPUs
ports/media/openal/build.sh x86_64     # one or more
```

Sources: `$ZDOS_PORTS_SRC/openal` (`OPENAL_SRC=...`), unchanged. The version for ZDOS is taken from `CMakeLists.txt`.

- The sound goes out through `SDL2.ZDL`. No recording.
- x86 and x86-64: SSE to SSE4.1, picked at run time. ARM64: NEON. RISC-V: C++.
- `config.h` stands for the four headers CMake makes.
- `exports.def` only grows at its end.

In a program: `#include <AL/al.h>`, `zdos-cc prog.c -lopenal -o PROG.APP`.
