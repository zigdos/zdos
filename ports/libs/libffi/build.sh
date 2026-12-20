#!/usr/bin/env bash
# libffi: libffi.a, ffi.h and ffitarget.h in sdk-ports/include/<arch>.
#   build.sh [x86|x86_64|arm64|riscv64]...   (none: all)
source "$(dirname "$0")/../../common.sh"
LIBFFI_SRC=${LIBFFI_SRC:-$SRC_ROOT/libffi}
BUILD=$ZIGDOS/build/libffi
[ -f "$LIBFFI_SRC/configure" ] && [ -f "$LIBFFI_SRC/include/ffi.h.in" ] ||
    die "no libffi release in $LIBFFI_SRC (LIBFFI_SRC=...)"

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
    echo "=== libffi for $arch ==="
    # Closures in memory that is writable and executable at once:
    (
        cd "$obj"
        CC="$CC" CCAS="$CC" AR="$SDK/bin/zdos-ar" RANLIB="$SDK/bin/zdos-ranlib" \
            "$LIBFFI_SRC/configure" --host="$host" --build="$(gcc -dumpmachine)" \
            --disable-shared --enable-static --disable-docs --disable-multi-os-directory \
            --disable-exec-static-tramp --disable-symvers --prefix=/usr
    ) >"$obj/configure.log" 2>&1 || die "configure failed: $obj/configure.log"
    make -s -C "$obj" -j"$(cpus)" >"$obj/make.log" 2>&1 || die "make failed: $obj/make.log"
    install_file "$obj/.libs/libffi.a" "sdk-ports/lib/$arch"
    # They differ by CPU:
    install_file "$obj/include/ffi.h" "sdk-ports/include/$arch"
    install_file "$obj/include/ffitarget.h" "sdk-ports/include/$arch"
done
