# Ogg Vorbis

Xiph's `libogg` 1.3.6 and the decoder of `libvorbis` 1.3.7 as one static library, `liboggvorbis.a`. Glest and FTEQW play their music with it.

```sh
ports/media/vorbis/build.sh            # all CPUs
ports/media/vorbis/build.sh x86_64     # one or more
```

Sources: `$ZDOS_PORTS_SRC/libogg` (`OGG_SRC=...`) and `$ZDOS_PORTS_SRC/libvorbis` (`VORBIS_SRC=...`), unchanged.

In a program: `#include <vorbis/vorbisfile.h>`, `zdos-cc prog.c -loggvorbis -o PROG.APP`.
