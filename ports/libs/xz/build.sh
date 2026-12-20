#!/usr/bin/env bash
# XZ Utils' liblzma: liblzma.a, lzma.h and lzma/ in sdk-ports.
#   build.sh [x86|x86_64|arm64|riscv64]...   (none: all)
source "$(dirname "$0")/../../common.sh"
XZ_SRC=${XZ_SRC:-$SRC_ROOT/xz}
BUILD=$ZIGDOS/build/xz
[ -f "$XZ_SRC/configure" ] && [ -f "$XZ_SRC/src/liblzma/api/lzma.h" ] ||
    die "no XZ Utils release in $XZ_SRC (XZ_SRC=...)"

for arch in $(arches "$@"); do
    select_arch "$arch"
    case $arch in
        x86) host=i686-linux-gnu ;;
        x86_64) host=x86_64-linux-gnu ;;
        arm64) host=aarch64-linux-gnu ;;
        riscv64) host=riscv64-linux-gnu ;;
    esac
    obj=$BUILD/$arch
    rm -rf "$obj"
    mkdir -p "$obj"
    echo "=== liblzma for $arch ==="
    # The library alone, one thread, no assembly:
    (
        cd "$obj"
        CC="$CC" AR="$SDK/bin/zdos-ar" RANLIB="$SDK/bin/zdos-ranlib" \
            "$XZ_SRC/configure" --host="$host" --build="$(gcc -dumpmachine)" \
            --disable-shared --enable-static --disable-threads --disable-assembler \
            --disable-xz --disable-xzdec --disable-lzmadec --disable-lzmainfo \
            --disable-lzma-links --disable-scripts --disable-doc --disable-nls \
            --disable-sandbox --disable-symbol-versions --prefix=/usr
    ) >"$obj/configure.log" 2>&1 || die "configure failed: $obj/configure.log"
    make -s -C "$obj/src/liblzma" -j"$(cpus)" >"$obj/make.log" 2>&1 ||
        die "make failed: $obj/make.log"
    install_file "$obj/src/liblzma/.libs/liblzma.a" "sdk-ports/lib/$arch"
done
inc=$ZIGDOS/build/sdk-ports/include
rm -rf "$inc/lzma"
install_file "$XZ_SRC/src/liblzma/api/lzma.h" sdk-ports/include
mkdir -p "$inc/lzma"
cp "$XZ_SRC"/src/liblzma/api/lzma/*.h "$inc/lzma/"
