#!/usr/bin/env bash
# Zstandard's library: libzstd.a, zstd.h, zstd_errors.h and zdict.h
# in sdk-ports.
#   build.sh [x86|x86_64|arm64|riscv64]...   (none: all)
source "$(dirname "$0")/../../common.sh"
ZSTD_SRC=${ZSTD_SRC:-$SRC_ROOT/zstd}
BUILD=$ZIGDOS/build/zstd
L=$ZSTD_SRC/lib
[ -f "$L/zstd.h" ] && [ -f "$L/compress/zstd_compress.c" ] ||
    die "no Zstandard sources in $ZSTD_SRC (ZSTD_SRC=...)"
# One thread, no assembly, no old formats; no tracing (its hooks are
# weak symbols, which ZDOS's programs can't have):
FLAGS="-O2 -I$L -I$L/common -DZSTD_DISABLE_ASM -DZSTD_LEGACY_SUPPORT=0 -DZSTD_TRACE=0 -DXXH_NAMESPACE=ZSTD_"

for arch in $(arches "$@"); do
    select_arch "$arch"
    obj=$BUILD/$arch
    rm -rf "$obj"
    mkdir -p "$obj"
    echo "=== Zstandard for $arch ==="
    for s in "$L"/common/*.c "$L"/compress/*.c "$L"/decompress/*.c "$L"/dictBuilder/*.c; do
        $CC $FLAGS -c "$s" -o "$obj/$(basename "${s%.c}").o" &
        while [ "$(jobs -r | wc -l)" -ge "$(cpus)" ]; do wait -n; done
    done
    wait
    zig ar rcs "$obj/libzstd.a" "$obj"/*.o
    install_file "$obj/libzstd.a" "sdk-ports/lib/$arch"
done
for h in zstd.h zstd_errors.h zdict.h; do
    install_file "$L/$h" sdk-ports/include
done
