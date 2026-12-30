#!/usr/bin/env bash
# Flare (FLARE_SRC=..., its data FLARE_DATA=...): GAMES/FLARE/FLARE.APP
# from a patched copy of the sources in build/flare/tree; the game's
# files in build/GAMES/FLARE
#   build.sh [x86|x86_64|arm64|riscv64|metal-x86_64 ...]
#                                  CPUs or editions; none: all of them
source "$(dirname "$0")/../../common.sh"
PORT=$ZIGDOS/ports/games/flare
# Only install.sh copies these (tools/build/disks.zig reads this line):
exclude_from_img="GAMES/FLARE/mods GAMES/FLARE/Flare.LNT SYSTEM/Menu/Programs/Games/Flare.LNT"
BUILD=$ZIGDOS/build/flare
FLARE_SRC=${FLARE_SRC:-$SRC_ROOT/flare/flare-engine}
DATA=${FLARE_DATA:-$SRC_ROOT/flare/flare-game}
TREE=$BUILD/tree
PATCH=$PORT/flare-zdos.patch
[ -f "$FLARE_SRC/src/main.cpp" ] || die "no Flare in $FLARE_SRC"
[ -d "$DATA/mods/empyrean_campaign" ] || die "no game files in $DATA"
targets "$@"

if [ ! -f "$TREE/.patched" ] || [ "$PATCH" -nt "$TREE/.patched" ]; then
    mkdir -p "$TREE"
    rsync -a "$FLARE_SRC/src" "$TREE/"
    patch -s -p1 -d "$TREE" <"$PATCH" || die "the patch doesn't apply to $FLARE_SRC"
    touch "$TREE/.patched"
fi

version=$(sed -n 's/^Set (VERSION "\([0-9.]*\)").*/\1/p' "$FLARE_SRC/CMakeLists.txt")
IFS=. read -r major minor patch <<<"$version"
VERSION="-DFLARE_VER_MAJOR=${major:-0} -DFLARE_VER_MINOR=${minor:-0} -DFLARE_VER_PATCH=${patch:-0}"

FLAGS="-O2 -w -std=gnu++11 -fno-exceptions -fno-math-errno -DDATA_INSTALL_DIR=\"C:/GAMES/FLARE\"
    -I$PORT/include -I$ZIGDOS/build/sdk-ports/include/SDL2"

for arch in $ARCHS; do
    select_arch "$arch"
    need_port graphics/SDL libSDL2.a
    need_port media/vorbis liboggvorbis.a
    need_port graphics/libpng libpng.a
    need_port graphics/libjpeg libjpeg.a
    need_port libs/zlib libz.a
    obj=$BUILD/$arch
    mkdir -p "$obj"
    newest=$(ls -t "$PORT"/include/*.h "$PORT/build.sh" "$TREE/.patched" | head -1)
    todo=() objs=()
    # main.cpp includes the file of its platform
    for s in $(ls "$TREE"/src/*.cpp | grep -v /Platform) "$PORT"/*.cpp; do
        o=$obj/$(basename "$s" .cpp).o
        objs+=("$o")
        [ "$o" -nt "$s" ] && [ "$o" -nt "$newest" ] || todo+=("$s" "$o")
    done
    if [ ${#todo[@]} -gt 0 ]; then
        export CC FLAGS
        printf '%s\n' "${todo[@]}" | xargs -P "${JOBS:-$(cpus)}" -n 2 bash -c '
            ${CC/zdos-cc/zdos-c++} $FLAGS -c "$0" -o "$1" ||
                { rm -f "$1"; echo "$0" >&2; exit 1; }' || die "not compiled for $arch"
    fi
    $CC $VERSION -c "$PORT/version.c" -o "$obj/version.o"
    ${CC/zdos-cc/zdos-c++} --fullscreen "${objs[@]}" "$obj/version.o" \
        -lSDL2 -loggvorbis -lfreetype -lpng -ljpeg -lz -o "$obj/FLARE.APP"
    ls -l "$obj/FLARE.APP"
done

mkdir -p "$ZIGDOS/build/GAMES/FLARE/mods"
rsync -a "$FLARE_SRC/mods/default" "$FLARE_SRC/mods/mods.txt" "$DATA"/{LICENSE,CREDITS}.txt \
    "$DATA"/mods/{fantasycore,empyrean_campaign,centered_statbars} \
    "$ZIGDOS/build/GAMES/FLARE/mods/"
printf '[Shortcut]\nName=Flare\nTarget=%s\nIcon=%s\nDir=.\n' \
    'C:\GAMES\FLARE\FLARE.APP' 'C:\GAMES\FLARE\flare.png' >"$ZIGDOS/build/GAMES/FLARE/Flare.LNT"
echo "Copied to build/GAMES/FLARE"
for arch in $ARCHS; do
    select_arch "$arch"
    for e in $EDITIONS; do
        install_file "$BUILD/$arch/FLARE.APP" "$e/GAMES/FLARE"
        install_file "$PORT/README.md" "$e/GAMES/FLARE"
        icon_png "$FLARE_SRC/distribution/Flare.ico" "$e/GAMES/FLARE/flare.png"
    done
    shortcut Games Flare 'C:\GAMES\FLARE\FLARE.APP' 'C:\GAMES\FLARE\flare.png'
done
