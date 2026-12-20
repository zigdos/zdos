# FFmpeg with x264, LAME and WebP

[FFmpeg](https://ffmpeg.org) 9.0.2 with x264 video, LAME MP3 and libwebp image encoding, as one library, `C:\LIBS\FFMPEG9.ZDL` (a copy per program), with its three tools: `FFPROBE.APP`, `FFMPEG.APP` and `FFPLAY.APP` (on SDL 2, `C:\LIBS\SDL2.ZDL`). This build is GPL-licensed because it enables FFmpeg's GPL-only `libx264` integration; see `docs/COPYING/FFMPEG.TXT`, x264's `COPYING`, `docs/COPYING/LAME.TXT`, and the WebP license and patent grant in `docs/COPYING/WEBP*.TXT`.

```sh
ports/media/ffmpeg264/build.sh         # all CPUs (or: x86_64 arm64 ...)
zig build                              # puts them onto drive C:
```

Sources: FFmpeg's git clone in `$ZDOS_PORTS_SRC/FFmpeg` (`../FFmpeg` when that variable is unset; `FFMPEG_SRC=...`); `build.sh` exports its tag `n9.0.2` into `build/ffmpeg/src` (the clone's checkout is not touched). A release tree works too. For each CPU it first builds x264, LAME, libwebp and SDL 2 (for FFPLAY) if their stubs or `.ZDL` are missing, from `$ZDOS_PORTS_SRC/x264`, `mp3lame`, `libwebp` and SDL's (`X264_SRC=...`, `MP3LAME_SRC=...`, `WEBP_SRC=...`). Objects and configure output are in `build/ffmpeg/<arch>/`, the same output folders as the LGPL-only FFmpeg port, so this build replaces those artifacts. The version for ZDOS is taken from `RELEASE`.

## How it is made

- FFmpeg's own `configure` and `make`, `zdos-cc` as the compiler (`--target-os=none --enable-cross-compile`), static libraries.
- `ffmpeg-zdos.patch`, the only change to the sources:
  - x86-64: two pieces of assembly (H.264's intra deblocking, swresample's resampler) kept data in the red zone below the stack pointer, where ZDOS's interrupts write; they get stack space instead. `build.sh` stops if another such piece appears.
  - ffplay offers yuv420p first, so SDL converts its frames with SSE2 instead of ffplay with swscale in C.
  - ffplay includes `ffplay_bar.c` (copied in by `build.sh`): the control bar, volume above 100% (mixed by ffplay, as the SDL mixer wraps samples there), and a chosen text subtitle track as the `subtitles` filter in the video filters. A seek while paused stays paused and silent.
  - The `subtitles` filter finds fonts through libass's provider of `C:\SYSTEM\TTF` (`Arimo-Regular.ttf` for what no font has) and keeps a file's track and fonts for the next filter of the same file: ffplay builds its filters anew after every seek.
- `FFMPEG9.ZDL`: `ffmpeg_zdl.c` (the export table) linked with libavfilter, libavformat, libavcodec, libswresample, libswscale and libavutil (`--gc-sections`).
- The table: the functions FFmpeg's export maps make public (`libavcodec/libavcodec.v` ...: `av*`, `avcodec_*`, `sws_*`, `swr_*` ...), without the libraries' private `avpriv_*`, in the order of `exports.def` (sorted when made, 1023 functions). It only grows at its end: `build.sh` stops when the libraries have a public function `exports.def` lacks; append it there.
- Data can't be imported (the table holds functions): the exported constants `av_aes_size`, `av_md5_size`, `av_sha_size` ... (the `av_*_size` of the hash and cipher modules) and the version strings `av_*_ffversion`, `swr_ffversion` are not reachable from programs; the tools use none of them. `av_*_alloc` of those modules works.
- Import stubs (`sdk/bin/zdos-stubs`) in one archive, installed under six names: `-lavcodec`, `-lavformat`, `-lavutil`, `-lavfilter`, `-lswscale`, `-lswresample` all give it, so ported software's link lines work unchanged. Headers: `build/sdk-ports/include/libav*`, `libsw*` (`make install-headers`).
- The tools: FFmpeg's `fftools` objects linked on the stubs (and `-lSDL2` for `FFPLAY`).
- x264: configure reads an architecture-specific `x264.pc` generated in `build/ffmpeg/<arch>/pkgconfig/`. Its include directory and `-lx264` resolve to `build/sdk-ports`; `FFMPEG9.ZDL` links the x264 import stubs, which make ZDOS load `X264.ZDL` from the program folder or `C:\LIBS`.
- `zdos-cc` searches `build/sdk-ports/include` before a build's own `-I`: FFmpeg itself is built on a view of it holding only SDL 2's headers (`build/ffmpeg/sdk-ports-view`), so the installed FFmpeg headers don't replace its sources' ones.

## Configure options and why

- x86-64: FFmpeg's SIMD assembly (`nasm` needed) with `--enable-pic`, so it addresses its tables relative to the instruction pointer: `build.sh` stops if the library gets a relocation other than a relative one. ZDOS doesn't turn on AVX (no `XSAVE`; tasks keep the SSE state), so FFmpeg's own check picks SSE2 ... SSE4.2 code, never AVX / AVX2. x86: `--disable-asm`, C only (its assembly, inline too, addresses tables absolutely or through a GOT; the BIOS edition has no SSE anyway). ARM64: its NEON assembly, with `--enable-pic`. RISC-V: its vector code, used where ZDOS offers vector registers (`cpu_features`, in `ffmpeg-zdos.patch`), else C.
- `--disable-everything` and then a subset (`COMPONENTS` in `build.sh`): decoders, demuxers, parser, encoders, muxers, filters, protocols.
- `--enable-gpl --enable-libx264 --enable-libmp3lame --enable-libwebp`, with their encoders in the enabled encoder list, including still and animated WebP. FFmpeg links their import stubs into `FFMPEG9.ZDL`, which loads `X264.ZDL`, `MP3LAME.ZDL` and `WEBP.ZDL` from the program folder or `C:\LIBS`.
- `--enable-zlib`: the zlib port, so `FFMPEG9.ZDL` loads `ZLIB.ZDL` (built first if missing); PNG and APNG, compressed MOV headers and Matroska tracks need it.
- `--disable-network`, `--disable-autodetect` (no other external libraries), `--disable-avdevice` (no capture or output devices), `--enable-pthreads`, `--enable-sdl2` (through `sdl2-config`).
- No `--enable-nonfree` (`docs/COPYING/FFMPEG.TXT`); this x264 variant is GPL, unlike `ports/media/ffmpeg`.
- `HAVE_DOS_PATHS 1` (set in `config.h` after `configure`, which turns it on only for Windows, OS/2 and DOS): `D:\FILM.MKV` is a file; without it FFmpeg takes `d:` for a protocol ("Protocol not found").

A decoder (or demuxer ...) more: add it to `COMPONENTS` in `build.sh` and run it again; `configure` runs again by itself. Should it bring a public function the table lacks (a parser's `av_*` ...), `build.sh` says so: append it to `exports.def`.

## Using it

```sh
FFPROBE VIDEO.MP4
FFMPEG -i SONG.MP3 SONG.WAV
FFMPEG -i INPUT.MP4 -c:v libx264 -preset ultrafast OUTPUT.MP4
FFMPEG -i INPUT.WAV -c:a libmp3lame -b:a 128k OUTPUT.MP3
FFMPEG -i INPUT.PNG -c:v libwebp -quality 75 OUTPUT.WEBP
FFMPEG -i INPUT.MP4 -vf fps=10 -c:v libwebp_anim OUTPUT.WEBP
FFMPEG -i VIDEO.MKV -f null -          # decode only (-benchmark: the times)
FFPLAY -autoexit VIDEO.MP4             # in a tab of its own, with sound
```

`FFPLAY` shows a control bar along the bottom of its window while the pointer moves or rests on it: the position across the full width (click or drag to seek), and under it play or pause, stop (back to the start, paused), loop (on: the file plays endlessly, as `-loop 0`), the audio and subtitle tracks (a click takes the next one, as the `a` and `t` keys do; text ones through the `subtitles` filter, which reads the whole file the first time), and the volume, up to 200% (the `9` and `0` keys go there too).

`FFMPEG` reads keys from standard input (`q` ends it): in batch files give it `-nostdin`. In a program: `zdos-cc prog.c -lavformat -lavcodec -lavutil -o PROG.APP` (`#include <libavformat/avformat.h>`).

## Limits

- x86, x86-64, and ARM64 builds and links verified; x264, LAME and WebP encoding tested on x86-64 ZDOS (metal under KVM, `tests/ports/ffmpeg-tests.py`).
- No network protocols, no hardware decoding.
- Sound with more channels (AC-3 5.1) is mixed down to stereo: ZDOS's SDL opens at most two channels, ffplay's swresample converts.
- Text subtitles (SubRip, ASS, inside MKV or MP4) are drawn by the `subtitles` filter (libass, `ports/libs/libass`), asked for with `-vf`: `FFPLAY -vf subtitles=FILM.SRT FILM.MP4`, or `-vf subtitles=FILM.MKV FILM.MKV` for the film's own (`t` and the control bar pick those too); `FFMPEG -i FILM.MP4 -vf subtitles=FILM.SRT OUT.MP4` burns them in. Their fonts come from `C:\SYSTEM\TTF`: Arial is Arimo, Times New Roman Tinos (the same widths), with their bold and italic; fonts the subtitles carry come first. Bitmap subtitles (DVD, PGS) `FFPLAY` shows by itself. `FFMPEG` also writes text subtitles out (`-c:s srt`, WebVTT, ASS).
- FFmpeg's `FILE` streams and descriptors are the library's own (a copy of the C library inside): `pipe:0` / `pipe:1` are the program's standard input and output all the same, as ZDOS gives both copies the same ones.
- `FFPLAY` draws through SDL's software renderer ("Failed to initialize a hardware accelerated renderer" is SDL's first try); yuv420p frames go to it as they are (SDL converts them, SSE2 on x86-64), others through swscale first.
- Without `-c` FFmpeg takes the format's default encoder, which this build lacks for WebM (VP9) and Ogg (Theora): name one. Vorbis and Opus encoders are FFmpeg's experimental ones: `-strict -2`.
- No AV1: FFmpeg's own `av1` decoder needs hardware decoding (dav1d is not ported).

## Tests

As [ffmpeg](../ffmpeg/README.md): `tests/ports/ffmpeg-tests.py`, with x264, LAME and WebP encoding too.
