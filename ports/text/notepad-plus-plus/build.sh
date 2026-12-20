#!/usr/bin/env bash
# Notepad++ (with Scintilla, Lexilla and Boost's regex search) from its
# sources on ZDOS's Win32: Notepad++.APP into C:\PROGRAMS\Notepad++
# with its languages' and styles' models (each user's settings made
# from them in %APPDATA%\Notepad++), themes, function lists,
# autocompletion files, and translations; a shortcut in the menu's
# Programs\Text editors. Its .rc files (UTF-8) through zdos-rc as one.
#   build.sh [x86|x86_64|arm64|riscv64]...   (none: all)
source "$(dirname "$0")/../../common.sh"
PORT=$ZIGDOS/ports/text/notepad-plus-plus
NPP_SRC=${NPP_SRC:-$SRC_ROOT/notepad-plus-plus}
BUILD=${NPP_BUILD:-$ZIGDOS/build/notepad-plus-plus}
TREE=$BUILD/tree
GEN=$BUILD/gen
[ -f "$NPP_SRC/PowerEditor/src/Notepad_plus.cpp" ] || die "no Notepad++ in $NPP_SRC (NPP_SRC=...)"

# SOURCES: Notepad++'s (times kept, writable), the patched files fresh
# when changed (notepad-plus-plus-zdos.patch; its lines keep each
# file's endings, CRLF or LF, so only the changes are in it)
PATCHES=("$PORT/notepad-plus-plus-zdos.patch")
PATCHED=$(sed -n 's|^+++ b/\([^[:space:]]*\).*|\1|p' "${PATCHES[@]}" | sort -u)
mkdir -p "$TREE"
excludes=(--exclude=/.git)
for f in $PATCHED; do excludes+=(--exclude="/$f"); done
(cd "$NPP_SRC" && rsync -a --chmod=u+w "${excludes[@]}" ./ "$TREE/")
stale=0
[ "$(cat "$BUILD/patches" 2>/dev/null)" != "${PATCHES[*]}" ] && stale=1
for f in $PATCHED; do
    if [ ! -f "$TREE/$f" ] || [ "$NPP_SRC/$f" -nt "$TREE/$f" ]; then stale=1; fi
    for pf in "${PATCHES[@]}"; do [ "$pf" -nt "$TREE/$f" ] && stale=1; done
done
if [ $stale = 1 ]; then
    for f in $PATCHED; do
        if [ -f "$NPP_SRC/$f" ]; then cp "$NPP_SRC/$f" "$TREE/$f" && chmod u+w "$TREE/$f"; else rm -f "$TREE/$f"; fi
    done
    for pf in "${PATCHES[@]}"; do
        [ -s "$pf" ] || continue
        patch -s -d "$TREE" -p1 <"$pf" || die "$(basename "$pf") doesn't apply to $NPP_SRC"
    done
    echo "${PATCHES[*]}" >"$BUILD/patches"
    # the objects of the files changed: made again (their sources newer)
    for f in $PATCHED; do [ -f "$TREE/$f" ] && touch "$TREE/$f"; done
fi

# GENERATED: NppLibsVersion.h, all.rc (generated.py); the
# sources' list (sources.py)
python3 "$PORT/generated.py" "$TREE" "$GEN" || die "generated.py failed"
python3 "$PORT/sources.py" "$TREE" >"$BUILD/compile.list" || die "sources.py failed"

# A Win32 program (zdos-cc --win32), Unicode, Release's defines as
# its CMake and MinGW builds set them (gcc-fixes.h: __try as try); no
# Direct2D (GDI drawing); warnings not errors (MSVC code)
SRC=$TREE/PowerEditor/src
WIN="--win32 -DUNICODE -D_UNICODE -DNDEBUG -DNOMINMAX -DOEMRESOURCE -D_USE_64BIT_TIME_T -D_WIN32_WINNT=0x0A00 -DWINVER=0x0A00
    -DNTDDI_VERSION=0x0A000006 -DDISABLE_D2D -w"
NPP_DEFS="-include $TREE/PowerEditor/gcc/gcc-fixes.h -I$GEN -I$TREE/scintilla/include -I$TREE/lexilla/include -I$SRC"
for d in $(cd "$SRC" && find WinControls MISC ScintillaComponent DarkMode uchardet pugixml json -type d); do
    NPP_DEFS="$NPP_DEFS -I$SRC/$d"
done
SCI_DEFS="-DSCI_OWNREGEX -DBOOST_REGEX_STANDALONE -I$TREE/boostregex -I$TREE/scintilla/include -I$TREE/scintilla/src
    -I$TREE/scintilla/win32"
LEX_DEFS="-I$TREE/lexilla/include -I$TREE/lexilla/lexlib -I$TREE/lexilla/src -I$TREE/scintilla/include"

for arch in $(arches "$@"); do
    select_arch "$arch"
    obj=$BUILD/$arch
    mkdir -p "$obj"
    # other flags than last time: every object again
    # and the SDK's headers and tools as they are (changed: all again)
    sdk_stamp=$(python3 -c 'import os,sys; print(max(os.path.getmtime(os.path.join(r, f)) for d in sys.argv[1:] for r, _, fs in os.walk(d) for f in fs))' \
        "$SDK/win" "$SDK/compat" "$SDK/bin")
    flags="$WIN|$NPP_DEFS|$SCI_DEFS|$LEX_DEFS|$sdk_stamp"
    if [ "$(cat "$obj/flags" 2>/dev/null)" != "$flags" ]; then
        rm -f "$obj"/*.o
        echo "$flags" >"$obj/flags"
    fi
    echo "=== Notepad++.APP for $arch ==="
    # each source into its object (named by its path), on every core
    export OBJ=$obj TREE SDK arch WIN NPP_DEFS SCI_DEFS LEX_DEFS
    xargs -P "$(cpus)" -L 1 bash -c '
        group=$1 src=$2
        rel=${src#"$TREE"/}
        o=$OBJ/$(echo "${rel%.*}" | tr "/" "_").o
        [ -f "$o" ] && [ "$o" -nt "$src" ] && exit 0
        case $group in npp) defs=$NPP_DEFS ;; sci) defs=$SCI_DEFS ;; *) defs=$LEX_DEFS ;; esac
        "$SDK/bin/zdos-c++" --arch=$arch $WIN -std=c++20 $defs -O2 -c "$src" -o "$o" 2>"$o.log" ||
            { echo "failed: $src ($o.log)"; exit 1; }
        rm -f "$o.log"' _ <"$BUILD/compile.list" || die "Notepad++'s sources didn't compile"
    wide=()
    [ "$arch" != x86 ] && wide=(-D _WIN64)
    rc_inc=()
    for d in $(cd "$SRC" && find . -type d); do rc_inc+=(-I "$SRC/$d"); done
    "$SDK/bin/zdos-rc" --arch="$arch" -c 65001 -D UNICODE -D _UNICODE -D OEMRESOURCE "${wide[@]}" "${rc_inc[@]}" -I "$GEN" \
        "$GEN/all.rc" "$obj/resource.o" >"$obj/rc.log" 2>&1 || die "the resources didn't compile: $obj/rc.log"
    $CC -I"$SRC" -c "$PORT/version.c" -o "$obj/version.o"
    objs=()
    while read -r group src; do
        rel=${src#"$TREE"/}
        objs+=("$obj/$(echo "${rel%.*}" | tr "/" "_").o")
    done <"$BUILD/compile.list"
    "$SDK/bin/zdos-c++" --arch="$arch" --win32 -o "$obj/Notepad++.APP" "${objs[@]}" "$obj/resource.o" "$obj/version.o" \
        >"$obj/link.log" 2>&1 || die "Notepad++ didn't link: $obj/link.log"
    for e in $EDITIONS; do
        dest=$e/PROGRAMS/Notepad++
        install_file "$obj/Notepad++.APP" "$dest"
        rm -f "$ZIGDOS/build/$dest/doLocalConf.xml"
        for m in langs.model.xml stylers.model.xml; do install_file "$SRC/$m" "$dest"; done
        for d in themes functionList; do
            for f in "$TREE/PowerEditor/installer/$d"/*.xml; do install_file "$f" "$dest/$d"; done
        done
        for f in "$TREE/PowerEditor/installer/APIs"/*.xml; do install_file "$f" "$dest/autoCompletion"; done
        for f in "$TREE/PowerEditor/installer/nativeLang"/*.xml; do install_file "$f" "$dest/localization"; done
        icon_png "$NPP_SRC/PowerEditor/src/icons/npp.ico" "$dest/Notepad++.png"
    done
    shortcut "Text editors" Notepad++ 'C:\PROGRAMS\Notepad++\Notepad++.APP' 'C:\PROGRAMS\Notepad++\Notepad++.png'
done
