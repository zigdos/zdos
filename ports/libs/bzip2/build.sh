#!/usr/bin/env bash
# bzip2's library: libbz2.a and bzlib.h in sdk-ports.
#   build.sh [x86|x86_64|arm64|riscv64]...   (none: all)
source "$(dirname "$0")/../../common.sh"
BZIP2_SRC=${BZIP2_SRC:-$SRC_ROOT/bzip2}
BUILD=$ZIGDOS/build/bzip2
[ -f "$BZIP2_SRC/bzlib.c" ] && [ -f "$BZIP2_SRC/bzlib.h" ] ||
    die "no bzip2 sources in $BZIP2_SRC (BZIP2_SRC=...)"
# The library's files, as in its Makefile:
FILES="blocksort huffman crctable randtable compress decompress bzlib"

for arch in $(arches "$@"); do
    select_arch "$arch"
    obj=$BUILD/$arch
    rm -rf "$obj"
    mkdir -p "$obj"
    echo "=== bzip2 for $arch ==="
    for f in $FILES; do
        $CC -O2 -D_FILE_OFFSET_BITS=64 -c "$BZIP2_SRC/$f.c" -o "$obj/$f.o" &
    done
    wait
    zig ar rcs "$obj/libbz2.a" "$obj"/*.o
    install_file "$obj/libbz2.a" "sdk-ports/lib/$arch"
done
install_file "$BZIP2_SRC/bzlib.h" sdk-ports/include
