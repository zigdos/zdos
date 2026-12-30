#!/usr/bin/env bash
# OpenAL Soft: OPENAL.ZDL, its headers and import stubs.
#   build.sh [x86|x86_64|arm64|riscv64]...   (none: all)
source "$(dirname "$0")/../../common.sh"
PORT=$ZIGDOS/ports/media/openal
OPENAL_SRC=${OPENAL_SRC:-$SRC_ROOT/openal}
BUILD=$ZIGDOS/build/openal
[ -f "$OPENAL_SRC/alc/alc.cpp" ] || die "no OpenAL Soft sources in $OPENAL_SRC (OPENAL_SRC=...)"

IFS=. read -r major minor patch <<<"$(sed -n "s/^ *VERSION \([0-9.]*\)$/\1/p" "$OPENAL_SRC/CMakeLists.txt" | head -1)"
[ -n "$patch" ] || die "no version in $OPENAL_SRC/CMakeLists.txt"

# The sources every system has, as CMakeLists.txt lists them, less EAX
sources() {
    awk '/^set\((COMMON|CORE|OPENAL|ALC)_SRCS/ { on = 1 } on { for (i = 1; i <= NF; i++) if ($i ~ /\.cpp\)?$/) { sub(/\)$/, "", $i); print $i } } on && /\)$/ { on = 0 }' \
        "$OPENAL_SRC/CMakeLists.txt"
    echo core/mixer/mixer_c.cpp
    for f in base loopback null sdl2; do echo "alc/backends/$f.cpp"; done
    echo fmt-11.2.0/src/format.cc
    case $1 in
        x86 | x86_64) for f in sse sse2 sse3 sse41; do echo "core/mixer/mixer_$f.cpp"; done ;;
        arm64) echo core/mixer/mixer_neon.cpp ;;
    esac
}

mkdir -p "$BUILD"
FUNCS=$BUILD/openal.funcs
sed -n 's/^X(\(.*\))$/\1/p' "$PORT/exports.def" >"$FUNCS"
export OPENAL_SRC
export FLAGS="-std=c++20 -O2 -w -DNDEBUG -DAL_BUILD_LIBRARY -DAL_ALEXT_PROTOTYPES -DAL_API= -DALC_API=
    -DALSOFT_VERSION=\"$major.$minor.$patch\" -DALSOFT_VERSION_NUM=$major,$minor,$patch,0 -DFMT_HEADER_ONLY=0
    -I$PORT -I$OPENAL_SRC -I$OPENAL_SRC/include -I$OPENAL_SRC/common -I$OPENAL_SRC/gsl/include
    -I$OPENAL_SRC/fmt-11.2.0/include -I$ZIGDOS/build/sdk-ports/include/SDL2"

for arch in $(arches "$@"); do
    select_arch "$arch"
    need_port graphics/SDL libSDL2.a
    echo "=== OPENAL.ZDL for $arch ==="
    obj=$BUILD/$arch
    mkdir -p "$obj"
    objs=() todo=()
    for s in $(sources "$arch"); do
        o=$obj/${s//\//_}.o
        objs+=("$o")
        [ "$o" -nt "$OPENAL_SRC/$s" ] && [ "$o" -nt "$PORT/config.h" ] && [ "$o" -nt "$PORT/build.sh" ] || todo+=("$s" "$o")
    done
    export CXX="$SDK/bin/zdos-c++ --arch=$arch"
    [ ${#todo[@]} -eq 0 ] || printf '%s\n' "${todo[@]}" | xargs -P "${JOBS:-$(cpus)}" -n 2 bash -c '
        case $0 in
            *_sse.cpp) simd=-msse ;;
            *_sse2.cpp) simd=-msse2 ;;
            *_sse3.cpp) simd=-msse3 ;;
            *_sse41.cpp) simd=-msse4.1 ;;
        esac
        $CXX $FLAGS ${simd:-} -c "$OPENAL_SRC/$0" -o "$1" || { rm -f "$1"; echo "$0" >&2; exit 1; }' ||
        die "not compiled for $arch"
    $CC -O2 -DZDOS_AL_MAJOR="$major" -DZDOS_AL_MINOR="$minor" -DZDOS_AL_PATCH="$patch" \
        -I"$PORT" -I"$OPENAL_SRC/include" -c "$PORT/openal_zdl.c" -o "$obj/zdl.o"
    $SDK/bin/zdos-c++ --arch="$arch" "$obj/zdl.o" "${objs[@]}" -lSDL2 -lm -Wl,--gc-sections -o "$obj/OPENAL.ZDL"
    $STUBS OPENAL "$FUNCS" "$obj/libopenal.a"
    install_app "$obj/OPENAL.ZDL" LIBS_3RD
    install_file "$obj/libopenal.a" "sdk-ports/lib/$arch"
done
mkdir -p "$ZIGDOS/build/sdk-ports/include/AL"
for h in al alc alext efx efx-presets; do install_file "$OPENAL_SRC/include/AL/$h.h" sdk-ports/include/AL; done
