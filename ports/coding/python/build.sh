#!/usr/bin/env bash
# CPython 3.14: PYTHON.APP and its standard library for C:\LIBS\PYTHON.
#   build.sh [x86|x86_64|arm64|riscv64]...   (none: all)
# A copy of CPython's sources (PYTHON_SRC=...) in build/python/src gets
# python-zdos.patch and zdos/; a Python of the same version for this
# computer is built from it first (build/python/host), then CPython's
# configure and make cross-compile with zdos-cc, modules built in.
source "$(dirname "$0")/../../common.sh"
PORT=$ZIGDOS/ports/coding/python
PYTHON_SRC=${PYTHON_SRC:-$SRC_ROOT/python}
BUILD=$ZIGDOS/build/python
TREE=$BUILD/src
[ -f "$PYTHON_SRC/Include/patchlevel.h" ] || die "no CPython in $PYTHON_SRC (PYTHON_SRC=...)"

# SOURCES

# Times kept; patched files fresh when changed:
PATCHED=$(sed -n 's|^+++ b/||p' "$PORT/python-zdos.patch")
mkdir -p "$TREE"
excludes=()
for f in $PATCHED; do excludes+=(--exclude="/$f"); done
(cd "$PYTHON_SRC" && rsync -a "${excludes[@]}" ./ "$TREE/")
stale=0
for f in $PATCHED; do
    if [ ! -f "$TREE/$f" ] || [ "$PYTHON_SRC/$f" -nt "$TREE/$f" ] || [ "$PORT/python-zdos.patch" -nt "$TREE/$f" ]; then stale=1; fi
done
if [ $stale = 1 ]; then
    for f in $PATCHED; do cp -p "$PYTHON_SRC/$f" "$TREE/$f"; done
    patch -s -d "$TREE" -p1 <"$PORT/python-zdos.patch" || die "python-zdos.patch doesn't apply to $PYTHON_SRC"
fi
# pyconfig.h includes zdos_python.h (the patch):
sync_files "$PORT/zdos" "$TREE/zdos"

# The version, from patchlevel.h (3.14.10; the library's folder 3.14):
VERSION=$(sed -n 's/^#define PY_VERSION *"\([0-9.]*\)".*/\1/p' "$TREE/Include/patchlevel.h")
[ -n "$VERSION" ] || die "no version in $TREE/Include/patchlevel.h"
SHORT=${VERSION%.*}

# HOST PYTHON

# configure's --with-build-python: freezes modules, makes the
# generated files and compiles the library's .pyc:
HOST=$BUILD/host/bin/python$SHORT
if [ "$("$HOST" -c 'import platform; print(platform.python_version())' 2>/dev/null)" != "$VERSION" ]; then
    echo "=== Python $VERSION for the build machine ==="
    mkdir -p "$BUILD/host-build"
    (cd "$BUILD/host-build" && "$TREE/configure" --prefix="$BUILD/host" --without-ensurepip >configure.log 2>&1 &&
        make -j"$(cpus)" >make.log 2>&1 && make install >install.log 2>&1) ||
        die "the build machine's Python failed: build/python/host-build/*.log"
fi

# STANDARD LIBRARY

# compile_lib ROOT DIR: DIR's .py files compiled, each .pyc naming its
# file as ZDOS does: ROOT/lib/x.py as C:\LIBS\PYTHON\lib\x.py
compile_lib() {
    "$HOST" -I - "$@" <<'PY'
import concurrent.futures, multiprocessing, os, py_compile, sys
root, top = sys.argv[1:3]
mode = py_compile.PycInvalidationMode.UNCHECKED_HASH
def one(src):
    name = 'C:\\LIBS\\PYTHON\\' + os.path.relpath(src, root).replace('/', '\\')
    py_compile.compile(src, dfile=name, doraise=True, invalidation_mode=mode)
files = [os.path.join(d, f) for d, _, fs in os.walk(top) for f in fs if f.endswith('.py')]
fork = multiprocessing.get_context('fork')
with concurrent.futures.ProcessPoolExecutor(mp_context=fork) as pool:
    list(pool.map(one, files, chunksize=32))
PY
}

# Lib/ without the tests, compiled
# (.pyc never checked against the .py: the files don't change):
LIB=$BUILD/lib/lib/python$SHORT
echo "=== the standard library ==="
mkdir -p "$LIB"
rsync -a --delete --exclude=__pycache__ --exclude=/test/ --exclude=/idlelib/idle_test/ \
    --exclude=/tkinter/test/ --exclude=/site-packages/ "$TREE/Lib/" "$LIB/"
# zoneinfo's time zones: the tzdata wheel, unpacked:
TZDATA=$(ls "$SRC_ROOT"/tzdata-*.whl 2>/dev/null | tail -1)
[ -n "$TZDATA" ] || die "no tzdata wheel (tzdata-*.whl) in $SRC_ROOT"
mkdir -p "$LIB/site-packages"
(cd "$LIB/site-packages" && rm -rf tzdata tzdata-*.dist-info && unzip -q "$TZDATA")
# pip installed, from ensurepip's wheel:
PIP=$(ls "$TREE"/Lib/ensurepip/_bundled/pip-*.whl | tail -1)
(cd "$LIB/site-packages" && rm -rf pip pip-*.dist-info && unzip -q "$PIP")
# its settings (sys.prefix's pip.conf): ZDOS's user is root
printf '[install]\nroot-user-action = ignore\n' >"$BUILD/lib/pip.conf"
compile_lib "$BUILD/lib" "$LIB" || die "compiling the standard library failed"

# Configured again when the patch, config.site or this script changed:
configured() {
    local f
    [ -f "$obj/Makefile" ] || return 1
    for f in "$PORT/python-zdos.patch" "$PORT/config.site" "$PORT/build.sh"; do
        [ "$f" -nt "$obj/Makefile" ] && return 1
    done
    return 0
}

for arch in $(arches "$@"); do
    select_arch "$arch"
    need_port libs/zlib libz.a ZLIB.ZDL
    need_port databases/sqlite libsqlite3.a SQLITE.ZDL
    need_port libs/mbedtls libmbedtls.a
    need_port libs/libffi libffi.a
    need_port libs/bzip2 libbz2.a
    need_port libs/xz liblzma.a
    need_port libs/zstd libzstd.a
    need_port libs/tcltk libtcl9.1.a
    # _tkinter: Tk on the Win32 libraries (their stubs without WinMain),
    # with Tk's cursors and icons in tk_base.o:
    tcltk="--win32-libs $ZIGDOS/build/sdk-ports/lib/$arch/tk_base.o -ltcl9tk9.1 -ltcl9.1 -lz"
    obj=$BUILD/$arch
    mkdir -p "$obj"
    echo "=== PYTHON.APP for $arch ==="

    # CONFIGURE

    # zdos_python.o (paths, the version) goes in with LIBS; x86 for
    # the BIOS edition without HACL*'s SSE and AVX2 parts (x86_64's
    # AVX2 used where the processor has it):
    # -Wno-date-time: zig cc refuses the build's date in sys.version:
    case $arch in
        x86) host=i686-pc-zdos simd="ax_cv_check_cflags__Werror__msse__msse2__msse3__msse4_1__msse4_2=no
            ax_cv_check_cflags__Werror__mavx2=no" ;;
        x86_64) host=x86_64-pc-zdos simd= ;;
        arm64) host=aarch64-unknown-zdos simd= ;;
        riscv64) host=riscv64-unknown-zdos simd= ;;
    esac
    if [ ! "$obj/zdos_python.o" -nt "$TREE/zdos/zdos_python.c" ]; then
        $CC -O2 -Wall -I"$TREE/Include" -c "$TREE/zdos/zdos_python.c" -o "$obj/zdos_python.o"
        rm -f "$obj/python"
    fi
    if ! configured; then
        (cd "$obj" && env CONFIG_SITE="$PORT/config.site" MODULE_BUILDTYPE=static $simd \
            "$TREE/configure" --build="$("$TREE/config.guess")" --host=$host --prefix=/C:/LIBS/PYTHON \
            --with-build-python="$HOST" --disable-shared --without-ensurepip --disable-test-modules \
            --disable-ipv6 --with-pkg-config=no --without-mimalloc --without-readline \
            --without-system-libmpdec --without-system-expat \
            CC="$CC" CXX="${CC/zdos-cc/zdos-c++}" AR="$SDK/bin/zdos-ar" RANLIB="$SDK/bin/zdos-ranlib" \
            CFLAGS=-Wno-date-time CPPFLAGS="-I$TREE/zdos" LIBS="$obj/zdos_python.o" ZLIB_LIBS=-lz LIBSQLITE3_LIBS=-lsqlite3 \
            LIBFFI_LIBS=-lffi BZIP2_LIBS=-lbz2 LIBLZMA_LIBS=-llzma LIBZSTD_LIBS=-lzstd TCLTK_LIBS="$tcltk" \
            >configure.log 2>&1) || die "configure failed: build/python/$arch/configure.log"
    fi

    # _ssl on Mbed TLS (zdos/_ssl_mbedtls.c), its object in zdos/:
    mkdir -p "$obj/zdos"
    printf '*static*\n_ssl ../zdos/_ssl_mbedtls.c -lmbedtls -lmbedx509 -lmbedcrypto\n' >"$obj/Setup.local.new"
    if cmp -s "$obj/Setup.local.new" "$obj/Modules/Setup.local"; then
        rm "$obj/Setup.local.new"
    else
        mv "$obj/Setup.local.new" "$obj/Modules/Setup.local"
    fi

    # MAKE

    # python, and pybuilddir.txt's sysconfig data:
    make -C "$obj" -j"$(cpus)" python pybuilddir.txt >"$obj/make.log" 2>&1 ||
        die "make failed: build/python/$arch/make.log"
    # ZDOS loads only relative relocations:
    other=$(readelf -r --wide "$obj/python" | awk '/^[0-9a-f]+ / && $3 !~ /_RELATIVE$/ { print $3 }' | sort -u)
    [ -z "$other" ] || die "python has relocations ZDOS can't load: $other"
    make_app "$obj/python" "$obj/PYTHON.APP"

    # INSTALL

    install_app "$obj/PYTHON.APP" APPS_3RD
    # lib-dynload, empty (no shared modules): sys.exec_prefix's landmark:
    data=$obj/lib/lib/python$SHORT
    rm -rf "$obj/lib"
    mkdir -p "$data/lib-dynload"
    cp "$obj/$(cat "$obj/pybuilddir.txt")"/_sysconfig* "$data/"
    compile_lib "$obj/lib" "$data" || die "compiling the build's data failed"
    for e in $EDITIONS; do
        mkdir -p "$ZIGDOS/build/$e/LIBS_3RD/PYTHON"
        rsync -a --delete "$BUILD/lib/" "$obj/lib/" "$ZIGDOS/build/$e/LIBS_3RD/PYTHON/"
        echo "Copied to build/$e/LIBS_3RD/PYTHON"
    done
    # PIP at the prompt (PIP INSTALL ...):
    printf '@PYTHON.APP -m pip %%*\r\n' >"$obj/PIP.CMD"
    install_app "$obj/PIP.CMD" APPS_3RD
    # IDLE in the menu (its console closed with it):
    shortcut IDEs IDLE 'C:\APPS\PYTHON.APP' "C:\\LIBS\\PYTHON\\lib\\python$SHORT\\idlelib\\Icons\\idle_48.png" \
        'Args=-m idlelib' CloseOnExit=yes
done
