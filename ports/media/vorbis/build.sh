#!/usr/bin/env bash
# libogg and the decoder of libvorbis: liboggvorbis.a and its headers
# in sdk-ports (-loggvorbis).
#   build.sh [x86|x86_64|arm64|riscv64]...   (none: all)
source "$(dirname "$0")/../../common.sh"
PORT=$ZIGDOS/ports/media/vorbis
OGG_SRC=${OGG_SRC:-$SRC_ROOT/libogg}
VORBIS_SRC=${VORBIS_SRC:-$SRC_ROOT/libvorbis}
[ -f "$OGG_SRC/src/framing.c" ] || die "no libogg sources in $OGG_SRC (OGG_SRC=...)"
[ -f "$VORBIS_SRC/lib/vorbisfile.c" ] || die "no libvorbis sources in $VORBIS_SRC (VORBIS_SRC=...)"
BUILD=$ZIGDOS/build/vorbis
FLAGS="-O2 -w -I$PORT/include -I$OGG_SRC/include -I$VORBIS_SRC/include -I$VORBIS_SRC/lib"
SRCS="$OGG_SRC/src/bitwise.c $OGG_SRC/src/framing.c"
for f in analysis bitrate block codebook envelope floor0 floor1 info lookup lpc lsp mapping0 mdct \
    psy registry res0 sharedbook smallft synthesis vorbisfile window; do
    SRCS="$SRCS $VORBIS_SRC/lib/$f.c"
done

for arch in $(arches "$@"); do
    select_arch "$arch"
    obj=$BUILD/$arch
    mkdir -p "$obj"
    echo "=== liboggvorbis.a for $arch ==="
    objs=()
    for s in $SRCS; do
        o=$obj/$(basename "$s" .c).o
        objs+=("$o")
        $CC $FLAGS -c "$s" -o "$o"
    done
    rm -f "$obj/liboggvorbis.a"
    zig ar rcs "$obj/liboggvorbis.a" "${objs[@]}"
    install_file "$obj/liboggvorbis.a" "sdk-ports/lib/$arch"
done
for h in "$OGG_SRC"/include/ogg/{ogg,os_types}.h "$PORT/include/ogg/config_types.h"; do
    install_file "$h" sdk-ports/include/ogg
done
for h in codec vorbisfile; do install_file "$VORBIS_SRC/include/vorbis/$h.h" sdk-ports/include/vorbis; done
