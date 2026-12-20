#!/usr/bin/env bash
# Lite XL (a text editor in Lua): C:\APPS\LITE.APP and its data in
# C:\DATA\LITE, on ZDOS's SDL 2 through sdl3-shim.c (Lite XL is
# written for SDL 3), Lua 5.5 (ports/coding/lua's), PCRE2 and FREETYPE.ZDL.
# Lite XL's sources (LITE_SRC=...) copied into build/lite/tree and
# patched there (lite-zdos.patch); a shortcut in Programs\Text editors.
#   build.sh [x86|x86_64|arm64|riscv64]...   (none: all)
source "$(dirname "$0")/../../common.sh"
PORT=$ZIGDOS/ports/text/lite
LITE_SRC=${LITE_SRC:-$SRC_ROOT/lite}
LUA_SRC=${LUA_SRC:-$SRC_ROOT/lua/src}
# PCRE2 as Notepad3 ships it:
PCRE2_SRC=${PCRE2_SRC:-$SRC_ROOT/Notepad3/scintilla/pcre2/src}
BUILD=${LITE_BUILD:-$ZIGDOS/build/lite}
TREE=$BUILD/tree
[ -f "$LITE_SRC/src/main.c" ] || die "no Lite XL in $LITE_SRC (LITE_SRC=...)"
[ -f "$LUA_SRC/onelua.c" ] || die "no onelua.c in $LUA_SRC (LUA_SRC=...)"
[ -f "$PCRE2_SRC/pcre2_compile.c" ] || die "no PCRE2 in $PCRE2_SRC (PCRE2_SRC=...)"

# SOURCES: Lite's (times kept), the patched files fresh when changed
PATCH=$PORT/lite-zdos.patch
PATCHED=$(sed -n 's|^+++ b/||p' "$PATCH")
mkdir -p "$TREE"
excludes=(--exclude=/.git --exclude=/subprojects)
for f in $PATCHED; do excludes+=(--exclude="/$f"); done
(cd "$LITE_SRC" && rsync -a --chmod=u+w "${excludes[@]}" ./ "$TREE/")
stale=0
for f in $PATCHED; do
    if [ ! -f "$TREE/$f" ] || [ "$LITE_SRC/$f" -nt "$TREE/$f" ] || [ "$PATCH" -nt "$TREE/$f" ]; then stale=1; fi
done
if [ $stale = 1 ]; then
    for f in $PATCHED; do cp "$LITE_SRC/$f" "$TREE/$f" && chmod u+w "$TREE/$f"; done
    patch -s -d "$TREE" -p1 <"$PATCH" || die "lite-zdos.patch doesn't apply to $LITE_SRC"
fi

# The version, from meson.build's project():
ver=$(sed -n "s/^ *version *: *'\([0-9][0-9.]*\)'.*/\1/p" "$LITE_SRC/meson.build" | head -1)
[ -n "$ver" ] || die "no version in $LITE_SRC/meson.build"
IFS=. read -r v1 v2 v3 _ <<EOF
$ver
EOF

# PCRE2's sources in build/lite/pcre2 with the headers its own build
# makes (8-bit, Unicode, no JIT; Notepad3's config.h is MSVC's):
PINC=$BUILD/pcre2
mkdir -p "$PINC"
for f in "$PCRE2_SRC"/*.c "$PCRE2_SRC"/*.h; do
    n=$(basename "$f")
    [ "$n" = config.h ] || [ "$n" = pcre2.h ] && continue
    cmp -s "$f" "$PINC/$n" || cp -p "$f" "$PINC/$n"
done
cmp -s "$PCRE2_SRC/pcre2.h.generic" "$PINC/pcre2.h" || cp "$PCRE2_SRC/pcre2.h.generic" "$PINC/pcre2.h"
cmp -s "$PCRE2_SRC/config.h.generic" "$PINC/config.h" || cp "$PCRE2_SRC/config.h.generic" "$PINC/config.h"
cmp -s "$PCRE2_SRC/pcre2_chartables.c.dist" "$PINC/pcre2_chartables.c" ||
    cp "$PCRE2_SRC/pcre2_chartables.c.dist" "$PINC/pcre2_chartables.c"
PCRE2_FILES="auto_possess chkdint compile compile_cgroup compile_class config context convert
    dfa_match error extuni find_bracket jit_compile maketables match match_data match_next newline
    ord2utf pattern_info script_run serialize string_utils study substitute substring tables ucd
    valid_utf xclass"
PCRE2_FLAGS="-O2 -w -DHAVE_CONFIG_H -DPCRE2_CODE_UNIT_WIDTH=8 -DPCRE2_STATIC -DSUPPORT_UNICODE -I$PINC"

LITE_FILES="api/api.c api/renderer.c api/regex.c api/system.c api/process.c api/utf8.c
    api/dirmonitor.c api/dirmonitor/dummy.c arena_allocator.c renderer.c renwindow.c rencache.c main.c"
PORTS=$ZIGDOS/build/sdk-ports/include
# lua_assert: in the public headers of Lua 5.4, not of 5.5
LITE_FLAGS="-O2 -Wno-unused-parameter -DLITE_PROJECT_VERSION_STR=\"$ver\" -DPCRE2_STATIC -Dlua_assert(c)=((void)0)
    -I$PORT/include -I$TREE/src -I$TREE/resources/include -I$LUA_SRC -I$PINC -I$PORTS"

# Objects made again when their source, the patch or this script is newer:
fresh() {
    [ "$1" -nt "$2" ] && [ "$1" -nt "$PATCH" ] && [ "$1" -nt "$PORT/build.sh" ] && [ "$1" -nt "$PORT/include/SDL3/SDL.h" ]
}

for arch in $(arches "$@"); do
    select_arch "$arch"
    need_port graphics/SDL libSDL2.a SDL2.ZDL
    obj=$BUILD/$arch
    mkdir -p "$obj/pcre2" "$obj/src/api/dirmonitor"
    # main.c doesn't know this CPU's name:
    tuple=()
    [ "$arch" = riscv64 ] && tuple=('-DLITE_ARCH_TUPLE="riscv64-zdos"')
    echo "=== LITE.APP for $arch ==="
    objs=()
    pids=()
    run() {
        "$@" &
        pids+=($!)
        if [ ${#pids[@]} -ge "$(cpus)" ]; then
            for p in "${pids[@]}"; do wait "$p" || die "compiling failed"; done
            pids=()
        fi
    }
    for f in $PCRE2_FILES; do
        src=$PINC/pcre2_$f.c
        o=$obj/pcre2/$f.o
        objs+=("$o")
        fresh "$o" "$src" || run $CC $PCRE2_FLAGS -c "$src" -o "$o"
    done
    o=$obj/pcre2/chartables.o
    objs+=("$o")
    fresh "$o" "$PINC/pcre2_chartables.c" || run $CC $PCRE2_FLAGS -c "$PINC/pcre2_chartables.c" -o "$o"
    # Lua as ports/coding/lua builds it, a library here; "\" between
    # folders (package.config, Lite's PATHSEP):
    o=$obj/lua.o
    objs+=("$o")
    fresh "$o" "$LUA_SRC/onelua.c" || run $CC -O2 -DMAKE_LIB '-DLUA_DIRSEP="\\"' -I"$LUA_SRC" \
        -include "$ZIGDOS/ports/coding/lua/luaconf-zdos.h" -c "$LUA_SRC/onelua.c" -o "$o"
    for f in $LITE_FILES; do
        o=$obj/src/${f%.c}.o
        objs+=("$o")
        fresh "$o" "$TREE/src/$f" || run $CC $LITE_FLAGS ${tuple[@]+"${tuple[@]}"} -c "$TREE/src/$f" -o "$o"
    done
    o=$obj/sdl3-shim.o
    objs+=("$o")
    fresh "$o" "$PORT/sdl3-shim.c" || run $CC $LITE_FLAGS -Wall -Wextra -c "$PORT/sdl3-shim.c" -o "$o"
    # the header's kind and version:
    o=$obj/program.o
    objs+=("$o")
    run $CC -DLITE_MAJOR="$v1" -DLITE_MINOR="${v2:-0}" -DLITE_PATCH="${v3:-0}" -c "$PORT/program.c" -o "$o"
    for p in ${pids[@]+"${pids[@]}"}; do wait "$p" || die "compiling failed"; done
    $CC "${objs[@]}" -lSDL2 -lfreetype -lm -o "$obj/lite.app"
    other=$(readelf -r --wide "$obj/lite.elf" | awk '/^[0-9a-f]+ / && $3 !~ /_RELATIVE$/ { print $3 }' | sort -u)
    [ -z "$other" ] || die "lite.app has non-relative relocations: $other"

    install_app "$obj/lite.app" APPS_3RD LITE.APP
    shortcut "Text editors" "Lite XL" 'C:\APPS\LITE.APP' 'C:\DATA\LITE\lite.png'
done

# Its data (C:\DATA\LITE, main.c finds it there): core with its
# version, fonts, plugins, colors
DATA=$ZIGDOS/build/DATA/LITE
mkdir -p "$DATA"
for d in core fonts plugins colors; do
    rsync -a --delete "$TREE/data/$d/" "$DATA/$d/"
done
sed "s/@PROJECT_VERSION@/$ver/" "$TREE/data/core/start.lua" >"$DATA/core/start.lua"
icon_png "$LITE_SRC/resources/icons/icon.ico" DATA/LITE/lite.png
echo "Data in build/DATA/LITE"
