#!/usr/bin/env bash
# MuPDF (PDF, XPS, EPUB, CBZ ... viewer and tools): MUPDF.APP, its
# viewer on SDL 2 (sdl_main.c), and MUTOOL.APP. A copy of MuPDF's
# sources (MUPDF_SRC=...) in build/mupdf/tree, built by its own
# Makefile with the SDK (no OCR, barcodes, curl; fonts: Base 14 and
# Droid Sans Fallback for CJK).
#   build.sh [x86|x86_64|arm64|riscv64]...   (none: all)
source "$(dirname "$0")/../../common.sh"
PORT=$ZIGDOS/ports/text/mupdf
MUPDF_SRC=${MUPDF_SRC:-$SRC_ROOT/mupdf}
BUILD=${MUPDF_BUILD:-$ZIGDOS/build/mupdf}
TREE=$BUILD/tree
[ -f "$MUPDF_SRC/source/fitz/document.c" ] || die "no MuPDF in $MUPDF_SRC (MUPDF_SRC=...)"

# MuPDF's sources (times kept; its make writes generated/ there),
# without the parts left out:
mkdir -p "$TREE"
(cd "$MUPDF_SRC" && rsync -a --chmod=u+w --exclude=/.git --exclude=/build \
    --exclude=/thirdparty/{curl,tesseract,leptonica,zxing-cpp,zint,freeglut} ./ "$TREE/")

ver=$(sed -n 's/^#define FZ_VERSION "\(.*\)"/\1/p' "$MUPDF_SRC/include/mupdf/fitz/version.h")
[ -n "$ver" ] || die "no version in $MUPDF_SRC/include/mupdf/fitz/version.h"

# Fonts: no Noto, SIL, CJK extended:
FLAGS="-DTOFU -DTOFU_CJK_EXT"
SDL_INC=$ZIGDOS/build/sdk-ports/include/SDL2

# the menu's picture (C:\DATA\MUPDF):
icon_png "$MUPDF_SRC/docs/logo/mupdf-icon-72.png" DATA/MUPDF/mupdf.png

for arch in $(arches "$@"); do
    select_arch "$arch"
    need_port graphics/SDL libSDL2.a SDL2.ZDL
    obj=$BUILD/$arch
    mkdir -p "$obj"
    echo "=== MuPDF $ver for $arch ==="
    CXX=${CC/zdos-cc/zdos-c++}
    $CC -c "$PORT/version.c" -I"$TREE/include" -o "$obj/version.o"
    # the libraries and mutool, by MuPDF's Makefile (OS: none of its
    # own, so nothing is asked of pkg-config):
    make -C "$TREE" -j"$(cpus)" OS=zdos build=release OUT="$obj" \
        CC="$CC" CXX="$CXX" AR="$ZIGDOS/sdk/bin/zdos-ar" \
        HAVE_X11=no HAVE_GLUT=no HAVE_OBJCOPY=no HAVE_LIBCRYPTO=no HAVE_CURL=no \
        HAVE_PTHREAD=yes PTHREAD_LIBS= shared=no \
        USE_TESSERACT=no USE_ZXINGCPP=no USE_LIBARCHIVE=no \
        XCFLAGS="$FLAGS" XLIBS="$obj/version.o" libs tools >"$obj/make.log" 2>&1 ||
        die "MuPDF didn't build: $obj/make.log"
    # the viewer:
    for s in "$PORT/sdl_main.c" "$TREE/platform/x11/pdfapp.c"; do
        $CC -O2 -w $FLAGS -I"$TREE/include" -I"$TREE/platform/x11" -I"$SDL_INC" \
            -c "$s" -o "$obj/$(basename "$s" .c).o"
    done
    $CC "$obj/sdl_main.o" "$obj/pdfapp.o" "$obj/version.o" "$obj/libmupdf.a" "$obj/libmupdf-third.a" \
        -lSDL2 -lm -o "$obj/mupdf.app"
    make_app "$obj/mutool" "$obj/mutool.app"
    for p in mupdf mutool; do
        elf=$obj/$p.elf
        [ $p = mutool ] && elf=$obj/mutool
        other=$(readelf -r --wide "$elf" | awk '/^[0-9a-f]+ / && $3 !~ /_RELATIVE$/ { print $3 }' | sort -u)
        [ -z "$other" ] || die "$p has non-relative relocations: $other"
    done
    install_app "$obj/mupdf.app" APPS_3RD MUPDF.APP
    install_app "$obj/mutool.app" APPS_3RD MUTOOL.APP
    shortcut Office MuPDF 'C:\APPS\MUPDF.APP' 'C:\DATA\MUPDF\mupdf.png'
done
