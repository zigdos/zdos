#!/usr/bin/env bash
# Glest (GLEST_SRC=..., its data GLEST_DATA=...): GAMES/GLEST/GLEST.APP
# from a patched copy of the sources in build/glest/tree; the game's
# files in build/GAMES/GLEST
#   build.sh [x86|x86_64|arm64|riscv64|metal-x86_64 ...] [all]
#                                  CPUs or editions; none: all of them
# all: every faction, tileset, map, scenario, and tutorial
source "$(dirname "$0")/../../common.sh"
PORT=$ZIGDOS/ports/games/glest
# Only install.sh copies these (tools/build/disks.zig reads this line):
exclude_from_img="GAMES/GLEST/data GAMES/GLEST/maps GAMES/GLEST/scenarios GAMES/GLEST/techs GAMES/GLEST/tilesets GAMES/GLEST/tutorials GAMES/GLEST/Glest.LNT SYSTEM/Menu/Programs/Games/Glest.LNT"
BUILD=$ZIGDOS/build/glest
DATA=${GLEST_DATA:-$SRC_ROOT/glest/glest-data}
GLEST_SRC=${GLEST_SRC:-$SRC_ROOT/glest/glest-engine}
LUA_SRC=${LUA_SRC:-$SRC_ROOT/lua/src}
TREE=$BUILD/tree
PATCH=$PORT/glest-zdos.patch
[ -f "$GLEST_SRC/source/game/main/main.cpp" ] || die "no Glest in $GLEST_SRC"
[ -f "$LUA_SRC/lua.h" ] || die "no Lua in $LUA_SRC"

all=
other_argument() {
    [ "$1" = all ] || die "unknown argument $1 (a CPU, an edition, or all)"
    all=1
}
targets "$@"
[ -d "$DATA/techs/glestpack" ] || die "no game files in $DATA"

D=techs/glestpack
if [ -n "$all" ]; then
    files=(data maps scenarios techs tilesets tutorials)
else
    factions="magic natives persians tech"
    files=(data maps $D/glestpack.xml $D/commondata $D/lang $D/resources tilesets/autumn)
    for f in $factions; do files+=("$D/factions/$f"); done
    # the scenarios and tutorials these factions are enough for:
    for d in "$DATA"/scenarios/*/ "$DATA"/tutorials/*/; do
        d=${d%/} x=$d/${d##*/}.xml
        [ -f "$x" ] || continue
        for f in $(sed -n 's/.*<player.*faction="\([^"]*\)".*/\1/p' "$x"); do
            [[ " $factions " = *" $f "* ]] || continue 2
        done
        files+=("${d#"$DATA/"}" "tilesets/$(sed -n 's/.*<tileset value="\([^"]*\)".*/\1/p' "$x")")
    done
fi

if [ ! -f "$TREE/.patched" ] || [ "$PATCH" -nt "$TREE/.patched" ]; then
    mkdir -p "$TREE"
    rsync -a "$GLEST_SRC/source" "$GLEST_SRC/external" "$GLEST_SRC/mk" "$GLEST_SRC/LICENSE" "$TREE/"
    patch -s -p1 -d "$TREE" <"$PATCH" || die "the patch doesn't apply to $GLEST_SRC"
    touch "$TREE/.patched"
fi

# ZDOS's OpenGL headers, without <windows.h>
GL=$BUILD/include
mkdir -p "$GL/GL"
cp "$PORT/include/GL/glew.h" "$SDK/win/GL/glu.h" "$GL/GL/"
sed 's|#include "../windows.h"|#include <stdint.h>\
#if defined(__x86_64__)\
#define WINAPI __attribute__((ms_abi))\
#elif defined(__i386__)\
#define WINAPI __attribute__((stdcall))\
#else\
#define WINAPI\
#endif\
#define INT_PTR intptr_t|' "$SDK/win/GL/gl.h" >"$GL/GL/gl.h"

# Shadows drawn with textures alone, units picked without reading
# the picture back from the graphics card
sed -e 's/^CheckGlCaps=.*/CheckGlCaps=false/' \
    -e 's/^Shadows=.*/Shadows=Projected/' -e '$aSelectionType=selectbuf' \
    "$TREE/mk/shared/glest.ini" >"$BUILD/glest.ini"

L=source/shared_lib
G=source/game
version=$(sed -n 's/^#define GAME_VERSION "Glest \([0-9.]*\)".*/\1/p' "$TREE/$L/include/versions.h")
IFS=. read -r major minor patch <<<"$version"
VERSION="-DGLEST_VER_MAJOR=${major:-0} -DGLEST_VER_MINOR=${minor:-0} -DGLEST_VER_PATCH=${patch:-0}"

SHARED="compression feathery_ftp graphics graphics/gl lua map platform/common platform/miniupnpc platform/posix platform/sdl sound sound/openal util xml"
GAME="ai facilities game global graphics gui main menu network sound steam steamshim type_instances types world"
INC="-I$GL -I$PORT/include -I$PORT -I$TREE/$L/sources -I$TREE/$L/include/xml/rapidxml -I$TREE/external/libircclient/include -I$LUA_SRC -I$ZIGDOS/build/sdk-ports/include/SDL2"
for d in $SHARED; do INC="$INC -I$TREE/$L/include/$d"; done
for d in $GAME; do INC="$INC -I$TREE/$G/$d"; done
FLAGS="-O2 -w -fno-strict-aliasing -DNDEBUG -DDATADIR=C:/GAMES/GLEST/ -DHAVE_ZLIB -DHAVE_SYS_IOCTL_H
    -DMINIUPNPC_SET_SOCKET_TIMEOUT -D_BSD_SOURCE -DUSE_FTGL -DCURL_STATICLIB $INC"

sources() {
    (
        cd "$TREE"
        for d in $SHARED; do ls "$L/sources/$d"/*.c "$L/sources/$d"/*.cpp 2>/dev/null || true; done
        for d in $GAME; do ls "$G/$d"/*.c "$G/$d"/*.cpp 2>/dev/null || true; done
        echo external/libircclient/src/libircclient.c
    ) | sed "s|^|$TREE/|"
    ls "$LUA_SRC"/*.c | grep -vE '/(lua|luac|onelua|ltests)\.c$'
    echo "$PORT/text.cpp"
}

for arch in $ARCHS; do
    select_arch "$arch"
    need_port graphics/SDL libSDL2.a
    need_port media/openal libopenal.a OPENAL.ZDL
    need_port media/vorbis liboggvorbis.a
    need_port graphics/libpng libpng.a
    need_port graphics/libjpeg libjpeg.a
    need_port libs/zlib libz.a
    need_port libs/mbedtls libmbedtls.a
    need_port libs/curl libcurl.a
    obj=$BUILD/$arch
    mkdir -p "$obj"
    newest=$(ls -t "$PORT"/include/*/*.h "$PORT/build.sh" "$TREE/.patched" | head -1)
    todo=() objs=()
    while read -r s; do
        o=${s#"$TREE/"}
        o=${o#"$PORT/"}
        o=${o#"$LUA_SRC/"}
        o=$obj/${o//\//_}.o
        objs+=("$o")
        [ "$o" -nt "$s" ] && [ "$o" -nt "$newest" ] || todo+=("$s" "$o")
    done < <(sources)
    if [ ${#todo[@]} -gt 0 ]; then
        export CC FLAGS LUA_SRC
        export LUACONF=$ZIGDOS/ports/coding/lua/luaconf-zdos.h
        printf '%s\n' "${todo[@]}" | xargs -P "${JOBS:-$(cpus)}" -n 2 bash -c '
            case $0 in
                "$LUA_SRC"/*) $CC -O2 -w -include "$LUACONF" -c "$0" -o "$1" ;;
                *.c) $CC $FLAGS -fcommon -c "$0" -o "$1" ;;
                *) ${CC/zdos-cc/zdos-c++} $FLAGS -std=gnu++11 -c "$0" -o "$1" ;;
            esac || { rm -f "$1"; echo "$0" >&2; exit 1; }' || die "not compiled for $arch"
    fi
    $CC $VERSION -c "$PORT/version.c" -o "$obj/version.o"
    ${CC/zdos-cc/zdos-c++} --win32-libs --fullscreen "${objs[@]}" "$obj/version.o" \
        -lopengl -lopenal -loggvorbis -lSDL2 -lcurl -lmbedtls -lmbedx509 -lmbedcrypto -lfreetype -lpng -ljpeg -lz -o "$obj/GLEST.APP"
    ls -l "$obj/GLEST.APP"
done

mkdir -p "$ZIGDOS/build/GAMES/GLEST"
(cd "$DATA" && rsync -aR "${files[@]}" "$ZIGDOS/build/GAMES/GLEST/")
printf '[Shortcut]\nName=Glest\nTarget=%s\nIcon=%s\nDir=.\nArgs=--data-path=.\n' \
    'C:\GAMES\GLEST\GLEST.APP' 'C:\GAMES\GLEST\glest.png' >"$ZIGDOS/build/GAMES/GLEST/Glest.LNT"
echo "Copied to build/GAMES/GLEST"
for arch in $ARCHS; do
    select_arch "$arch"
    for e in $EDITIONS; do
        install_file "$BUILD/$arch/GLEST.APP" "$e/GAMES/GLEST"
        install_file "$PORT/README.md" "$e/GAMES/GLEST"
        install_file "$BUILD/glest.ini" "$e/GAMES/GLEST"
        install_file "$TREE/mk/shared/glestkeys.ini" "$e/GAMES/GLEST"
        icon_png "$TREE/mk/shared/glest.ico" "$e/GAMES/GLEST/glest.png"
    done
    shortcut Games Glest 'C:\GAMES\GLEST\GLEST.APP' 'C:\GAMES\GLEST\glest.png'
done
