#!/usr/bin/env bash
# FTEQW (FTEQW_SRC=...) with LibreQuake and Counter-Strike:
# GAMES/FTEQW/FTEQW.APP, a patched copy of the sources in
# build/fteqw/tree; the games' files in build/GAMES
#   build.sh [x86|x86_64|arm64|riscv64|metal-x86_64 ...] [quake] [cs]
#                                  CPUs or editions; none: all
source "$(dirname "$0")/../../common.sh"
PORT=$ZIGDOS/ports/games/fteqw
# Only install.sh copies these (tools/build/disks.zig reads this line):
exclude_from_img="GAMES/QUAKE GAMES/CSTRIKE SYSTEM/Menu/Programs/Games/LibreQuake.LNT SYSTEM/Menu/Programs/Games/Counter-Strike.LNT"
BUILD=$ZIGDOS/build/fteqw
FTEQW_SRC=${FTEQW_SRC:-$SRC_ROOT/quake/fteqw}
TREE=$BUILD/tree
PATCH=$PORT/fteqw-zdos.patch
[ -f "$FTEQW_SRC/engine/Makefile" ] || die "no FTEQW in $FTEQW_SRC"

games=()
other_argument() {
    case $1 in
        quake | cs) games+=("$1") ;;
        *) die "unknown argument $1 (a CPU, an edition, quake, or cs)" ;;
    esac
}
targets "$@"
[ ${#games[@]} -gt 0 ] || games=(quake cs)

if [ ! -f "$TREE/.patched" ] || [ "$PATCH" -nt "$TREE/.patched" ]; then
    mkdir -p "$TREE"
    rsync -a --exclude=/engine/libs-* "$FTEQW_SRC/engine" "$FTEQW_SRC/plugins" "$FTEQW_SRC/LICENSE" "$TREE/"
    patch -s -p1 -d "$TREE" <"$PATCH" || die "the patch doesn't apply to $FTEQW_SRC"
    touch "$TREE/.patched"
fi

E=$TREE/engine
CFLAGS="-O2 -w -std=gnu11 -fno-strict-aliasing -DGLQUAKE -DMULTITHREAD -DCONFIG_FILE_NAME=config_zdos.h
    -DNO_GNUTLS -DFREETYPE_STATIC -DZLIB_STATIC -DLIBPNG_STATIC -DLIBJPEG_STATIC
    -I$PORT/include -include $PORT/include/prefix.h -I$E"
for d in client common gl server http qclib; do CFLAGS="$CFLAGS -I$E/$d"; done
CFLAGS="$CFLAGS -I$ZIGDOS/build/sdk-ports/include"

# THE ENGINE
for arch in $ARCHS; do
    select_arch "$arch"
    need_port libs/zlib libz.a
    need_port graphics/libpng libpng.a
    need_port graphics/libjpeg libjpeg.a
    need_port media/vorbis liboggvorbis.a
    obj=$BUILD/$arch
    mkdir -p "$obj"
    newest=$(ls -t "$PORT"/include/*.h "$PORT"/include/*/*.h | head -1)
    todo=() objs=()
    while read -r s; do
        o=$obj/$(basename "$s" .c).o
        objs+=("$o")
        [ "$o" -nt "$E/$s" ] && [ "$o" -nt "$newest" ] || todo+=("$s")
    done <"$PORT/sources.txt"
    $CC --win32 $CFLAGS -c "$PORT/zdos.c" -o "$obj/zdos.o" || die "zdos.c not compiled"
    objs+=("$obj/zdos.o")
    if [ ${#todo[@]} -gt 0 ]; then
        export CC CFLAGS E obj
        printf '%s\n' "${todo[@]}" | xargs -P "$(cpus)" -I{} bash -c '
            n=$(basename "{}" .c)
            [ "$n" != fragstats ] || CFLAGS="$CFLAGS -DFRAGSTATS"
            $CC --win32 $CFLAGS -c "$E/{}" -o "$obj/$n.o"' || die "not compiled for $arch"
    fi
    $CC --win32 "${objs[@]}" -lopengl -lws2 -ldsound -ldinput -lfreetype -lpng -ljpeg -lz -loggvorbis -lm -o "$obj/FTEQW.APP"
    ls -l "$obj/FTEQW.APP"
done

# THE GAMES
QUAKE=$SRC_ROOT/quake/librequake.zip
CS=$SRC_ROOT/CS
FILES=$BUILD/games
for g in "${games[@]}"; do
    newer=("$PORT/standins.py" "$PORT/bots.py" "$PORT/maps.py")
    [ "$g" != cs ] || [ ! -d "$CS/maps" ] || newer+=("$CS/maps")
    [ ! -f "$FILES/$g/.done" ] || [ -n "$(find "${newer[@]}" -newer "$FILES/$g/.done")" ] || continue
    rm -rf "${FILES:?}/$g"
    mkdir -p "$FILES/$g"
    case $g in
        quake)
            [ -f "$QUAKE" ] || die "no $QUAKE"
            unzip -q "$QUAKE" 'full/id1/*' -d "$FILES/$g"
            mv "$FILES/$g/full/id1" "$FILES/$g/id1"
            rm -r "$FILES/$g/full" "$FILES/$g/id1/docs/branding"
            ;;
        cs)
            for f in csv15full.exe tacticalretreat/{valve/package_valve,cstrike/package_cstrike}.pk3; do
                [ -f "$CS/$f" ] || die "no $CS/$f"
            done
            unpack=
            for f in "$CS"/{REWise,rewize}/build/rewise; do
                [ ! -x "$f" ] || unpack=$f
            done
            [ -n "$unpack" ] || die "no REWise/build/rewise or rewize/build/rewise in $CS"
            mkdir "$FILES/$g/setup"
            "$unpack" -x "$FILES/$g/setup" "$CS/csv15full.exe" >/dev/null || die "csv15full.exe not unpacked"
            mv "$FILES/$g/setup/%MAINDIR%/cstrike" "$FILES/$g/cstrike"
            rm -rf "$FILES/$g/setup" "$FILES/$g"/cstrike/{cl_dlls,dlls}
            mkdir "$FILES/$g/valve"
            cp "$CS/tacticalretreat/valve/package_valve.pk3" "$FILES/$g/valve/"
            cp "$CS/tacticalretreat/cstrike/package_cstrike.pk3" "$FILES/$g/cstrike/"
            [ ! -d "$CS/maps" ] || python3 "$PORT/maps.py" "$CS/maps" "$FILES/$g/cstrike" || die "maps not added"
            python3 "$PORT/standins.py" "$FILES/$g/cstrike" "$FILES/$g/valve" || die "no stand-ins"
            python3 "$PORT/bots.py" "$FILES/$g/cstrike/package_cstrike.pk3"
            ;;
    esac
    touch "$FILES/$g/.done"
done
# Half-Life's own files, if there are any, over the stand-ins:
if [ -d "$FILES/cs" ] && [ -d "$CS/halflife/valve" ]; then
    rsync -a --exclude=dlls --exclude=cl_dlls "$CS/halflife/valve/" "$FILES/cs/valve/"
fi

APP='C:\GAMES\FTEQW\FTEQW.APP'
SAVES='-homedir "%HOME%\.fteqw"'
PLAY_QUAKE="$SAVES -quake +set vid_vsync 1"
PLAY_CS="$SAVES -halflife -game cstrike +set vid_vsync 1 +set r_autoscale 0 +set bot_minClients 7"
for g in "${games[@]}"; do
    case $g in
        quake) to=QUAKE name=LibreQuake play=$PLAY_QUAKE ;;
        cs) to=CSTRIKE name=Counter-Strike play=$PLAY_CS ;;
    esac
    mkdir -p "$ZIGDOS/build/GAMES/$to"
    rsync -a --exclude=.done "$FILES/$g/" "$ZIGDOS/build/GAMES/$to/"
    printf '[Shortcut]\nName=%s\nTarget=%s\nIcon=%s\nDir=.\nArgs=-basedir . %s\n' \
        "$name" "$APP" 'C:\GAMES\FTEQW\fteqw.png' "$play" >"$ZIGDOS/build/GAMES/$to/$name.LNT"
    echo "Copied to build/GAMES/$to"
done
for arch in $ARCHS; do
    select_arch "$arch"
    for e in $EDITIONS; do
        install_file "$BUILD/$arch/FTEQW.APP" "$e/GAMES/FTEQW"
        install_file "$PORT/README.md" "$e/GAMES/FTEQW"
        icon_png "$TREE/engine/client/fte_eukara.ico" "$e/GAMES/FTEQW/fteqw.png"
    done
    for g in "${games[@]}"; do
        case $g in
            quake) shortcut Games LibreQuake "$APP" 'C:\GAMES\FTEQW\fteqw.png' "Args=-basedir C:\GAMES\QUAKE $PLAY_QUAKE" ;;
            cs) shortcut Games Counter-Strike "$APP" 'C:\GAMES\FTEQW\fteqw.png' "Args=-basedir C:\GAMES\CSTRIKE $PLAY_CS" ;;
        esac
    done
done
