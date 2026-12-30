#!/usr/bin/env bash
# Tcl and Tk 9.1: TCLSH.APP, WISH.APP, the script libraries for
# C:\LIBS\TCL9.1 and C:\LIBS\TK9.1, libtcl9.1.a, libtcl9tk9.1.a,
# tk_base.o and the headers in sdk-ports.
#   build.sh [x86|x86_64|arm64|riscv64]...   (none: all)
# Tcl is its UNIX build (configure, make); Tk its Windows code
# (win/Makefile.in's objects) with zdos-cc --win32 on Tcl's headers.
source "$(dirname "$0")/../../common.sh"
PORT=$ZIGDOS/ports/libs/tcltk
TCL_SRC=${TCL_SRC:-$SRC_ROOT/tcltk/tcl/tcl9.1.0}
TK_SRC=${TK_SRC:-$SRC_ROOT/tcltk/tk/tk9.1.0}
BUILD=$ZIGDOS/build/tcltk
[ -f "$TCL_SRC/unix/configure" ] && [ -f "$TCL_SRC/generic/tcl.h" ] ||
    die "no Tcl release in $TCL_SRC (TCL_SRC=...)"
[ -f "$TK_SRC/win/Makefile.in" ] && [ -f "$TK_SRC/generic/tk.h" ] ||
    die "no Tk release in $TK_SRC (TK_SRC=...)"

# The libraries' folders, by the version (9.1: TCL9.1, TK9.1):
VERSION=$(sed -n 's/^#define TCL_VERSION[[:space:]]*"\([0-9.]*\)".*/\1/p' "$TCL_SRC/generic/tcl.h")
TK_VERSION=$(sed -n 's/^#[[:space:]]*define TK_VERSION[[:space:]]*"\([0-9.]*\)".*/\1/p' "$TK_SRC/generic/tk.h")
[ -n "$VERSION" ] && [ -n "$TK_VERSION" ] || die "no versions in tcl.h and tk.h"
TCL_DIR=TCL$VERSION
TK_DIR=TK$TK_VERSION
TCL_LIB=libtcl$VERSION.a
TK_LIB=libtcl9tk$TK_VERSION.a

# Tk's objects (win/Makefile.in's TK_OBJS, TTK_OBJS, XLIB_OBJS),
# found in win/, generic/, generic/ttk/, unix/, xlib/: not tkMain2
# (Tk_MainExW), not tkWinAccessibility (OLEACC; tkzdos.c's instead)
tk_sources() {
    local o d
    awk '/^(TK_OBJS|TTK_OBJS|XLIB_OBJS)[[:space:]]*=/ { f = 1 } f { print } f && !/\\$/ { f = 0 }' \
        "$TK_SRC/win/Makefile.in" | tr ' \t\\' '\n\n\n' | sed -n 's/\.\$(OBJEXT)$//p' |
        grep -v -x -e tkMain2 -e tkWinAccessibility | while read -r o; do
        for d in win generic generic/ttk unix xlib; do
            if [ -f "$TK_SRC/$d/$o.c" ]; then
                echo "$TK_SRC/$d/$o.c"
                break
            fi
        done
    done
    echo "$PORT/win/tkzdos.c"
}

for arch in $(arches "$@"); do
    select_arch "$arch"
    case $arch in
        x86) host=i686-linux-gnu ;;
        x86_64) host=x86_64-linux-gnu ;;
        arm64) host=aarch64-linux-gnu ;;
        riscv64) host=riscv64-linux-gnu ;;
    esac
    need_port libs/zlib libz.a ZLIB.ZDL
    obj=$BUILD/$arch
    mkdir -p "$obj/tcl" "$obj/tk"

    # TCL

    # Static, no zipfs, no load (static packages only); the library's
    # path compiled in (TCL_LIBRARY), no package path (its ':'s split
    # /C:/...):
    flags="$host --disable-shared --disable-zipfs --disable-load"
    if [ ! -f "$obj/tcl/Makefile" ] || [ "$(cat "$obj/tcl/.flags" 2>/dev/null)" != "$flags" ] ||
        [ "$TCL_SRC/unix/configure" -nt "$obj/tcl/Makefile" ] || [ "$PORT/build.sh" -nt "$obj/tcl/Makefile" ]; then
        echo "=== configure Tcl for $arch ==="
        (
            cd "$obj/tcl"
            CC="$CC" AR="$SDK/bin/zdos-ar" RANLIB="$SDK/bin/zdos-ranlib" \
                "$TCL_SRC/unix/configure" --host="$host" --build="$(gcc -dumpmachine)" \
                --disable-shared --disable-zipfs --disable-load --with-tzdata=no --prefix=/C:/LIBS
        ) >"$obj/tcl/configure.log" 2>&1 || die "configure failed: $obj/tcl/configure.log"
        echo "$flags" >"$obj/tcl/.flags"
    fi
    echo "=== $TCL_LIB and TCLSH.APP for $arch ==="
    make -C "$obj/tcl" -j"$(cpus)" TCL_LIBRARY="/C:/LIBS/$TCL_DIR" TCL_PACKAGE_PATH= \
        TCL_BUILDTIME_LIBRARY="/C:/LIBS/$TCL_DIR" ABS_BUILD_DIR=/C:/APPS "$TCL_LIB" tclAppInit.o \
        >"$obj/tcl/make.log" 2>&1 || die "make failed: $obj/tcl/make.log"
    $CC -O2 -I"$TCL_SRC/generic" -c "$PORT/unix/version.c" -o "$obj/tcl/version.o"
    $CC -O2 "$obj/tcl/tclAppInit.o" "$obj/tcl/version.o" "$obj/tcl/$TCL_LIB" -lz -o "$obj/TCLSH.APP"

    # TK

    # Windows' headers, Tcl's UNIX ones; printf's ll and z as Tcl's
    # (not Microsoft's I64); Tcl_StatBuf the C library's struct stat;
    # the scripts' folder for tcl_findLibrary (tk::pkgconfig):
    tkflags="--win32 -O2 -w -I$obj/tk -I$PORT/win -I$TK_SRC/generic -I$TK_SRC/generic/ttk -I$TK_SRC/win
        -I$TK_SRC/xlib -I$TK_SRC/bitmaps -I$TCL_SRC/generic -DBUILD_tk -DBUILD_ttk -DSTATIC_BUILD=1
        -DMODULE_SCOPE=extern -D__USE_MINGW_ANSI_STDIO=1 -D__MINGW_PRINTF_FORMAT=__printf__
        -D__stat64=stat -DTCL_Z_MODIFIER=\"z\" -DTCL_T_MODIFIER=\"t\" -DNDEBUG -DHAVE_STDINT_H=1
        -DHAVE_INTPTR_T=1 -DHAVE_UINTPTR_T=1"
    tkflags=$(echo $tkflags)
    { echo "#define TK_VERSION_UUID \\"; cat "$TK_SRC/manifest.uuid"; echo; } >"$obj/tk/tkUuid.h.new"
    cmp -s "$obj/tk/tkUuid.h.new" "$obj/tk/tkUuid.h" && rm "$obj/tk/tkUuid.h.new" ||
        mv "$obj/tk/tkUuid.h.new" "$obj/tk/tkUuid.h"
    # other flags or port headers than last time: every object again:
    stamp="$tkflags $(cat "$PORT"/win/*.h "$PORT/build.sh" | cksum)"
    if [ "$(cat "$obj/tk/.flags" 2>/dev/null)" != "$stamp" ]; then
        rm -f "$obj/tk"/*.o
        echo "$stamp" >"$obj/tk/.flags"
    fi
    echo "=== $TK_LIB for $arch ==="
    tk_sources >"$obj/tk/sources.list"
    export TKCC="$CC $tkflags" TKOBJ="$obj/tk" TKPORT="$PORT/win" TKLIBDIR="/C:/LIBS/$TK_DIR"
    xargs -P "$(cpus)" -n 1 bash -c '
        src=$1; o=$TKOBJ/$(basename "${src%.c}").o
        [ -f "$o" ] && [ "$o" -nt "$src" ] && exit 0
        case $(basename "$src") in
            tkPkgConfig.c) extra="-DCFG_RUNTIME_SCRDIR=\"$TKLIBDIR\" -DCFG_RUNTIME_LIBDIR=\"/C:/LIBS\"" ;;
            *) extra= ;;
        esac
        $TKCC $extra -c "$src" -o "$o" 2>"$o.log" || { echo "failed: $src ($o.log)"; exit 1; }
        rm -f "$o.log"' _ <"$obj/tk/sources.list" || die "Tk's sources didn't compile"
    objs=()
    while read -r src; do objs+=("$obj/tk/$(basename "${src%.c}").o"); done <"$obj/tk/sources.list"
    rm -f "$obj/$TK_LIB"
    "$SDK/bin/zdos-ar" rcs "$obj/$TK_LIB" "${objs[@]}"

    # Tk's cursors, icon and directory dialog: an object for programs
    # with Tk (linked in, not from an archive):
    "$SDK/bin/zdos-rc" --arch="$arch" -I "$TK_SRC/win/rc" "$TK_SRC/win/rc/tk_base.rc" \
        "$obj/tk_base.o" >"$obj/rc.log" 2>&1 || die "Tk's resources didn't compile: $obj/rc.log"

    echo "=== WISH.APP for $arch ==="
    "$SDK/bin/zdos-rc" --arch="$arch" -I "$TK_SRC/win/rc" "$PORT/win/wish.rc" "$obj/wish_rc.o" \
        >"$obj/rc.log" 2>&1 || die "WISH's resources didn't compile: $obj/rc.log"
    $CC $tkflags -c "$PORT/win/wish.c" -o "$obj/wish.o"
    $CC --win32 -o "$obj/WISH.APP" "$obj/wish.o" "$obj/wish_rc.o" "$obj/$TK_LIB" "$obj/tcl/$TCL_LIB" -lz \
        >"$obj/link.log" 2>&1 || die "WISH didn't link: $obj/link.log"

    # INSTALL

    install_app "$obj/TCLSH.APP" APPS_3RD
    install_app "$obj/WISH.APP" APPS_3RD
    install_file "$obj/tcl/$TCL_LIB" "sdk-ports/lib/$arch"
    install_file "$obj/$TK_LIB" "sdk-ports/lib/$arch"
    install_file "$obj/tk_base.o" "sdk-ports/lib/$arch"
    # The script libraries (Windows' registry and dde packages left
    # out), the shortcut's picture beside Tk's:
    for e in $EDITIONS; do
        mkdir -p "$ZIGDOS/build/$e/LIBS_3RD/$TCL_DIR" "$ZIGDOS/build/$e/LIBS_3RD/$TK_DIR"
        rsync -a --delete --exclude=/registry/ --exclude=/dde/ "$TCL_SRC/library/" \
            "$ZIGDOS/build/$e/LIBS_3RD/$TCL_DIR/"
        echo "Copied to build/$e/LIBS_3RD/$TCL_DIR"
        rsync -a --delete --exclude=/WISH.png "$TK_SRC/library/" "$ZIGDOS/build/$e/LIBS_3RD/$TK_DIR/"
        # the console's colours readable on the dark theme:
        patch -s -d "$ZIGDOS/build/$e/LIBS_3RD/$TK_DIR" -p1 <"$PORT/console-zdos.patch"
        echo "Copied to build/$e/LIBS_3RD/$TK_DIR"
        icon_png "$TK_SRC/win/rc/wish.ico" "$e/LIBS_3RD/$TK_DIR/WISH.png"
    done
    shortcut IDEs Wish 'C:\APPS\WISH.APP' "C:\\LIBS\\$TK_DIR\\WISH.png"
done

# HEADERS

# What a program with Tcl and Tk includes (tcl.h, tk.h, Tk's X11/)
inc=$ZIGDOS/build/sdk-ports/include
for h in tcl.h tclDecls.h tclPlatDecls.h tclTomMath.h tclTomMathDecls.h; do
    install_file "$TCL_SRC/generic/$h" sdk-ports/include
done
for h in tk.h tkDecls.h tkPlatDecls.h tkIntXlibDecls.h; do
    install_file "$TK_SRC/generic/$h" sdk-ports/include
done
rm -rf "$inc/X11"
mkdir -p "$inc/X11"
cp "$TK_SRC"/xlib/X11/*.h "$inc/X11/"
echo "Copied to build/sdk-ports/include/X11"
