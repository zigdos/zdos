#!/usr/bin/env bash
# 7-Zip for Windows, from its sources on ZDOS's Win32: the file
# manager 7zFM.APP (Bundles/Fm: every format inside) into
# C:\PROGRAMS\7-Zip, a shortcut in the menu's Programs.
# 7-Zip's nmake makefile gives the sources and flags (sources.py);
# its .rc goes through zdos-rc.
#   build.sh [x86|x86_64|arm64|riscv64]...   (none: all)
source "$(dirname "$0")/../../common.sh"
PORT=$ZIGDOS/ports/tools/7-Zip
SEVENZIP_SRC=${SEVENZIP_SRC:-$SRC_ROOT/7z}
BUILD=${SEVENZIP_WIN_BUILD:-$ZIGDOS/build/7-Zip}
TREE=$BUILD/tree
BUNDLE=$TREE/CPP/7zip/Bundles/Fm
[ -f "$SEVENZIP_SRC/CPP/7zip/Bundles/Fm/makefile" ] || die "no 7-Zip in $SEVENZIP_SRC (SEVENZIP_SRC=...)"

# SOURCES: 7-Zip's (times kept, writable), patched files fresh
# when changed (7-Zip-zdos.patch: no volumes folder)
PATCHED=$(sed -n 's|^+++ b/||p' "$PORT/7-Zip-zdos.patch")
mkdir -p "$TREE"
excludes=()
for f in $PATCHED; do excludes+=(--exclude="/$f"); done
(cd "$SEVENZIP_SRC" && rsync -a --chmod=u+w "${excludes[@]}" ./ "$TREE/")
stale=0
for f in $PATCHED; do
    if [ ! -f "$TREE/$f" ] || [ "$SEVENZIP_SRC/$f" -nt "$TREE/$f" ] || [ "$PORT/7-Zip-zdos.patch" -nt "$TREE/$f" ]; then stale=1; fi
done
if [ $stale = 1 ]; then
    for f in $PATCHED; do cp "$SEVENZIP_SRC/$f" "$TREE/$f" && chmod u+w "$TREE/$f"; done
    patch -s -d "$TREE" -p1 <"$PORT/7-Zip-zdos.patch" || die "7-Zip-zdos.patch doesn't apply to $SEVENZIP_SRC"
fi
python3 "$PORT/sources.py" "$BUNDLE" >"$BUILD/sources.list" || die "sources.py failed"
# Not Z7_DEVICE_FILE: no raw disks (\\.\PhysicalDrive0) to open here
DEFS=$(head -1 "$BUILD/sources.list" | cut -d' ' -f2- | sed 's/-DZ7_DEVICE_FILE//')
# The C versions of what the makefile takes from assembler (.asm)
for f in AesOpt 7zCrcOpt XzCrc64Opt Sort LzFindOpt Sha1Opt Sha256Opt; do
    c=$TREE/C/$f.c
    [ -f "$c" ] && ! grep -qx "$c" "$BUILD/sources.list" && echo "$c" >>"$BUILD/sources.list"
done

# A Win32 program (zdos-cc --win32: Windows' headers and
# defines, 16-bit wchar_t; linked: WinMain's start, the Win32
# libraries), Unicode, warnings not errors (MSVC code)
WIN="--win32 -DUNICODE -D_UNICODE -Wno-error -w"

for arch in $(arches "$@"); do
    select_arch "$arch"
    obj=$BUILD/$arch
    mkdir -p "$obj"
    # other flags than last time: every object again
    if [ "$(cat "$obj/flags" 2>/dev/null)" != "$WIN $DEFS" ]; then
        rm -f "$obj"/*.o
        echo "$WIN $DEFS" >"$obj/flags"
    fi
    echo "=== 7zFM.APP for $arch ==="
    # each source into its object, 8 at a time
    export OBJ=$obj CCMD="$CC $WIN $DEFS" CXXMD="$SDK/bin/zdos-c++ --arch=$arch $WIN $DEFS"
    tail -n +2 "$BUILD/sources.list" | xargs -P "$(cpus)" -n 1 bash -c '
        src=$1; o=$OBJ/$(basename "${src%.*}").o
        [ -f "$o" ] && [ "$o" -nt "$src" ] && exit 0
        case $src in *.c) cc=$CCMD ;; *) cc=$CXXMD ;; esac
        $cc -O2 -c "$src" -o "$o" 2>"$o.log" || { echo "failed: $src ($o.log)"; exit 1; }
        rm -f "$o.log"' _ || die "7-Zip's sources didn't compile"
    "$SDK/bin/zdos-rc" --arch="$arch" -I "$BUNDLE" "$BUNDLE/resource.rc" "$obj/resource.o" >"$obj/rc.log" 2>&1 ||
        die "the resources didn't compile: $obj/rc.log"
    $CC $WIN -I "$TREE/C" -c "$PORT/version.c" -o "$obj/version.o"
    objs=()
    while read -r src; do objs+=("$obj/$(basename "${src%.*}").o"); done < <(tail -n +2 "$BUILD/sources.list")
    "$SDK/bin/zdos-c++" --arch="$arch" --win32 -o "$obj/7zFM.APP" "${objs[@]}" "$obj/resource.o" "$obj/version.o" \
        >"$obj/link.log" 2>&1 || die "7zFM didn't link: $obj/link.log"
    for e in $EDITIONS; do
        install_file "$obj/7zFM.APP" "$e/PROGRAMS/7-Zip"
        icon_png "$SEVENZIP_SRC/CPP/7zip/UI/FileManager/FM.ico" "$e/PROGRAMS/7-Zip/7zFM.png"
    done
    shortcut "" "7-Zip File Manager" 'C:\PROGRAMS\7-Zip\7zFM.APP' 'C:\PROGRAMS\7-Zip\7zFM.png'
done
