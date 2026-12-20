#!/usr/bin/env bash
# Notepad3 with Scintilla and Lexilla, from its sources, on ZDOS's Win32:
# Notepad3.APP and its Notepad3.ini (redirecting to each user's in
# %APPDATA%) into C:\PROGRAMS\Notepad3.
# A shortcut in the menu's Programs\Text editors. Its Visual Studio
# projects give the sources (sources.py), Release's defines; English
# built in (no language libraries); its .rc goes through zdos-rc.
#   build.sh [x86|x86_64|arm64|riscv64]...   (none: all)

# DISABLED:
exit

source "$(dirname "$0")/../../common.sh"
PORT=$ZIGDOS/ports/text/Notepad3
NOTEPAD3_SRC=${NOTEPAD3_SRC:-$SRC_ROOT/Notepad3}
BUILD=${NOTEPAD3_BUILD:-$ZIGDOS/build/Notepad3}
TREE=$BUILD/tree
GEN=$BUILD/gen
[ -f "$NOTEPAD3_SRC/src/Notepad3.vcxproj" ] || die "no Notepad3 in $NOTEPAD3_SRC (NOTEPAD3_SRC=...)"

# SOURCES: Notepad3's (times kept, writable), the patched files fresh
# when changed (Notepad3-zdos.patch; NOTEPAD3_TRACE=1: with
# Notepad3-trace.patch, a log of the start, the editor's window and
# the file dialogs on the console and serial port: OutputDebugString)
PATCHES=("$PORT/Notepad3-zdos.patch")
[ "${NOTEPAD3_TRACE:-0}" = 1 ] && PATCHES+=("$PORT/Notepad3-trace.patch")
PATCHED=$(sed -n 's|^+++ b/\([^[:space:]]*\).*|\1|p' "$PORT"/Notepad3-*.patch | sort -u)
mkdir -p "$TREE"
excludes=(--exclude=/.git)
for f in $PATCHED; do excludes+=(--exclude="/$f"); done
(cd "$NOTEPAD3_SRC" && rsync -a --chmod=u+w "${excludes[@]}" ./ "$TREE/")
stale=0
[ "$(cat "$BUILD/patches" 2>/dev/null)" != "${PATCHES[*]}" ] && stale=1
for f in $PATCHED; do
    if [ ! -f "$TREE/$f" ] || [ "$NOTEPAD3_SRC/$f" -nt "$TREE/$f" ]; then stale=1; fi
    for pf in "${PATCHES[@]}"; do [ "$pf" -nt "$TREE/$f" ] && stale=1; done
done
if [ $stale = 1 ]; then
    for f in $PATCHED; do
        if [ -f "$NOTEPAD3_SRC/$f" ]; then cp "$NOTEPAD3_SRC/$f" "$TREE/$f" && chmod u+w "$TREE/$f"; else rm -f "$TREE/$f"; fi
    done
    for pf in "${PATCHES[@]}"; do
        patch -s -d "$TREE" -p1 <"$pf" || die "$(basename "$pf") doesn't apply to $NOTEPAD3_SRC"
    done
    echo "${PATCHES[*]}" >"$BUILD/patches"
    # the objects of the files changed: made again (their sources newer)
    for f in $PATCHED; do [ -f "$TREE/$f" ] && touch "$TREE/$f"; done
fi

# GENERATED: VersionEx.h and the program's version (version.py), the
# sources' list (sources.py), the inline functions' definitions
# (files of inline.py's, some instead of a source)
python3 "$PORT/version.py" "$TREE" "$GEN" || die "version.py failed"
python3 "$PORT/sources.py" "$TREE" >"$BUILD/sources.list" || die "sources.py failed"
rm -rf "$GEN/inline"
python3 "$PORT/inline.py" "$TREE" "$GEN/inline" >"$BUILD/inline.list" || die "inline.py failed"
# group, source: the list compiled
{
    while read -r group src; do
        grep -q "^instead $src " "$BUILD/inline.list" && continue
        echo "$group $src"
    done <"$BUILD/sources.list"
    awk '$1 == "header" { print "src", $2 } $1 == "instead" { print "src", $3 }' "$BUILD/inline.list"
} >"$BUILD/compile.list"

# A Win32 program (zdos-cc --win32), Unicode, Release's defines; no
# Direct2D (GDI drawing); warnings not errors (MSVC code)
WIN="--win32 -DUNICODE -D_UNICODE -DNDEBUG -DSTATIC_BUILD -D_WIN32_WINNT=0x0A00 -DWINVER=0x0A00 -DNTDDI_VERSION=0x0A000006
    -DDISABLE_D2D -DD_NP3_WIN10_DARK_MODE -I$GEN -w -Wno-invalid-constexpr"
SRC_DEFS="-DMUI_BASE_LNG_EN_US -I$TREE/src -I$TREE/scintilla/include -I$TREE/lexilla -I$TREE/lexilla/include"
for d in crypto uchardet tinyexprcpp timsort uthash Config StyleLexers DarkMode ChooseFont; do SRC_DEFS="$SRC_DEFS -I$TREE/src/$d"; done
SCI_DEFS="-DNP3 -DNO_CXX11_REGEX -DSCI_OWNREGEX -DSCI_EMPTYCATALOGUE -DPCRE2_CODE_UNIT_WIDTH=8 -DPCRE2_STATIC -DHAVE_CONFIG_H
    -DSCI_LEXER -I$TREE/scintilla/include -I$TREE/scintilla/src -I$TREE/lexilla/include -I$TREE/scintilla/pcre2/src"
LXI_DEFS="-DSCI_LEXER -I$TREE/lexilla/include -I$TREE/lexilla/lexlib -I$TREE/lexilla/src -I$TREE/scintilla/include"

for arch in $(arches "$@"); do
    select_arch "$arch"
    obj=$BUILD/$arch
    mkdir -p "$obj"
    # other flags than last time: every object again
    # and the SDK's headers and tools as they are (changed: all again)
    sdk_stamp=$(python3 -c 'import os,sys; print(max(os.path.getmtime(os.path.join(r, f)) for d in sys.argv[1:] for r, _, fs in os.walk(d) for f in fs))' \
        "$SDK/win" "$SDK/compat" "$SDK/bin")
    flags="$WIN|$SRC_DEFS|$SCI_DEFS|$LXI_DEFS|$sdk_stamp|$arch-jit-msabi"
    if [ "$(cat "$obj/flags" 2>/dev/null)" != "$flags" ]; then
        rm -f "$obj"/*.o
        echo "$flags" >"$obj/flags"
    fi
    # PCRE2's JIT makes code for Win64 (_WIN64): called the same way
    # (SLJIT_FUNC), else the C side's System V calls miss
    SCI_ARCH_DEFS=$SCI_DEFS
    [ "$arch" = x86_64 ] && SCI_ARCH_DEFS="$SCI_DEFS -DSLJIT_FUNC=__attribute__((ms_abi))"
    export SCI_ARCH_DEFS
    echo "=== Notepad3.APP for $arch ==="
    # each source into its object (named by its path), 8 at a time
    export OBJ=$obj TREE GEN CC SDK arch WIN SRC_DEFS SCI_DEFS LXI_DEFS
    xargs -P "$(cpus)" -L 1 bash -c '
        group=$1 src=$2
        rel=${src#"$TREE"/}; rel=${rel#"$GEN"/}
        o=$OBJ/$(echo "${rel%.*}" | tr "/" "_").o
        [ -f "$o" ] && [ "$o" -nt "$src" ] && exit 0
        case $group in src) defs=$SRC_DEFS ;; scintilla) defs=$SCI_ARCH_DEFS ;; *) defs=$LXI_DEFS ;; esac
        case $src in
            *.c) cc="$CC $WIN -std=c17" ;;
            *) cc="$SDK/bin/zdos-c++ --arch=$arch $WIN -std=c++20" ;;
        esac
        $cc $defs -O2 -c "$src" -o "$o" 2>"$o.log" || { echo "failed: $src ($o.log)"; exit 1; }
        rm -f "$o.log"' _ <"$BUILD/compile.list" || die "Notepad3's sources didn't compile"
    wide=()
    [ "$arch" != x86 ] && wide=(-D _WIN64)
    "$SDK/bin/zdos-rc" --arch="$arch" -D MUI_BASE_LNG_EN_US "${wide[@]}" -I "$TREE/src" -I "$TREE/res" -I "$TREE/language" \
        -I "$GEN" "$TREE/src/Notepad3.rc" "$obj/resource.o" >"$obj/rc.log" 2>&1 ||
        die "the resources didn't compile: $obj/rc.log"
    $CC -c "$GEN/version.c" -o "$obj/version.o"
    objs=()
    while read -r group src; do
        rel=${src#"$TREE"/}
        rel=${rel#"$GEN"/}
        objs+=("$obj/$(echo "${rel%.*}" | tr "/" "_").o")
    done <"$BUILD/compile.list"
    "$SDK/bin/zdos-c++" --arch="$arch" --win32 -o "$obj/Notepad3.APP" "${objs[@]}" "$obj/resource.o" "$obj/version.o" \
        >"$obj/link.log" 2>&1 || die "Notepad3 didn't link: $obj/link.log"
    for e in $EDITIONS; do
        install_file "$obj/Notepad3.APP" "$e/PROGRAMS/Notepad3"
        # its settings: each user's (the ini beside it redirects to
        # %APPDATA%, made there at the first start)
        sed 's|^;Notepad3.ini=%APPDATA%|Notepad3.ini=%APPDATA%|' "$TREE/Build/Notepad3.ini" >"$BUILD/Notepad3.ini"
        install_file "$BUILD/Notepad3.ini" "$e/PROGRAMS/Notepad3"
        icon_png "$NOTEPAD3_SRC/res/Notepad3.ico" "$e/PROGRAMS/Notepad3/Notepad3.png"
    done
    shortcut "Text editors" Notepad3 'C:\PROGRAMS\Notepad3\Notepad3.APP' 'C:\PROGRAMS\Notepad3\Notepad3.png'
done
