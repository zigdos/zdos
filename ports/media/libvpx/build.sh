#!/usr/bin/env bash
# libvpx, VP8 and VP9: VPX.ZDL, its headers and import stubs.
#   build.sh [x86|x86_64|arm64|riscv64]...   (none: all)
source "$(dirname "$0")/../../common.sh"
PORT=$ZIGDOS/ports/media/libvpx
LIBVPX_SRC=${LIBVPX_SRC:-$SRC_ROOT/libvpx}
BUILD=$ZIGDOS/build/libvpx
[ -f "$LIBVPX_SRC/configure" ] || die "no libvpx sources in $LIBVPX_SRC (LIBVPX_SRC=...)"

VERSION=$(sed -n '1s/^[0-9-]* v\([0-9.]*\).*/\1/p' "$LIBVPX_SRC/CHANGELOG")
IFS=. read -r v1 v2 v3 <<<"$VERSION"
[ -n "$v3" ] || die "no version in $LIBVPX_SRC/CHANGELOG"
VERSION_FLAGS="-DZDOS_VPX_MAJOR=$v1 -DZDOS_VPX_MINOR=$v2 -DZDOS_VPX_PATCH=$v3"

mkdir -p "$BUILD"
FUNCS=$BUILD/libvpx.funcs
sed -n 's/^X(\(.*\))$/\1/p' "$PORT/exports.def" >"$FUNCS"

for arch in $(arches "$@"); do
    select_arch "$arch"
    # x86: the BIOS edition runs on CPUs without SIMD
    case $arch in
        x86 | riscv64) target="--target=generic-gnu" ;;
        x86_64) target="--target=x86_64-linux-gcc --as=nasm" ;;
        arm64) target="--target=arm64-linux-gcc --disable-runtime-cpu-detect" ;;
    esac
    obj=$BUILD/$arch
    mkdir -p "$obj"
    flags="$target --enable-pic --enable-static --disable-shared --enable-vp8 --enable-vp9
        --enable-vp9-highbitdepth --enable-multithread --enable-postproc --disable-examples
        --disable-tools --disable-docs --disable-unit-tests --disable-install-bins
        --disable-webm-io --disable-libyuv --disable-dependency-tracking"
    if [ ! -f "$obj/config.mk" ] || [ "$(cat "$obj/.flags" 2>/dev/null)" != "$flags" ]; then
        echo "=== configure libvpx for $arch ==="
        # shellcheck disable=SC2086
        (cd "$obj" && CC="$CC" CXX="$SDK/bin/zdos-c++ --arch=$arch" LD="$CC" AR="$SDK/bin/zdos-ar" \
            STRIP=true NM=nm "$LIBVPX_SRC/configure" $flags) >"$obj/configure.log" 2>&1 ||
            die "configure failed: $obj/configure.log"
        echo "$flags" >"$obj/.flags"
    fi
    echo "=== VPX.ZDL for $arch ==="
    make -s -C "$obj" -j"$(cpus)" libvpx.a >"$obj/make.log" 2>&1 || die "make failed: $obj/make.log"
    $CC -O2 $VERSION_FLAGS -I"$PORT" -c "$PORT/libvpx_zdl.c" -o "$obj/zdl.o"
    $CC "$obj/zdl.o" "$obj/libvpx.a" -lm -Wl,--gc-sections -o "$obj/VPX.ZDL"
    other=$(readelf -r --wide "$obj/VPX.elf" |
        awk '/^[0-9a-f]+ / && $3 !~ /_RELATIVE$/ { print $3 }' | sort -u)
    [ -z "$other" ] || die "VPX.ZDL has non-relative relocations: $other"
    $STUBS VPX "$FUNCS" "$obj/libvpx-stubs.a"
    install_app "$obj/VPX.ZDL" LIBS_3RD
    install_file "$obj/libvpx-stubs.a" "sdk-ports/lib/$arch" libvpx.a
done
mkdir -p "$ZIGDOS/build/sdk-ports/include/vpx"
cp "$LIBVPX_SRC"/vpx/{vp8,vp8cx,vp8dx,vpx_codec,vpx_decoder,vpx_encoder,vpx_ext_ratectrl,vpx_frame_buffer,vpx_image,vpx_integer,vpx_tpl}.h \
    "$ZIGDOS/build/sdk-ports/include/vpx/"
