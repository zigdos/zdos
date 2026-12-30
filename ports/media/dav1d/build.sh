#!/usr/bin/env bash
# dav1d, the AV1 decoder: DAV1D.ZDL, its headers and import stubs.
#   build.sh [x86|x86_64|arm64|riscv64]...   (none: all)
source "$(dirname "$0")/../../common.sh"
PORT=$ZIGDOS/ports/media/dav1d
DAV1D_SRC=${DAV1D_SRC:-$SRC_ROOT/dav1d}
BUILD=$ZIGDOS/build/dav1d
[ -f "$DAV1D_SRC/src/meson.build" ] || die "no dav1d sources in $DAV1D_SRC (DAV1D_SRC=...)"

VERSION=$(sed -n "s/^ *version: '\([0-9.]*\)',$/\1/p" "$DAV1D_SRC/meson.build")
IFS=. read -r v1 v2 v3 <<<"$VERSION"
[ -n "$v3" ] || die "no version in $DAV1D_SRC/meson.build"
VERSION_FLAGS="-DZDOS_DAV1D_MAJOR=$v1 -DZDOS_DAV1D_MINOR=$v2 -DZDOS_DAV1D_PATCH=$v3"

# The C files as src/meson.build lists them: once, and once for 8 and
# for 16 bits a sample
list() {
    awk -v from="^$1 = files" '$0 ~ from { on = 1; next } on && /^\)/ { exit } on' \
        "$DAV1D_SRC/src/meson.build" | tr -d "', "
}
ONCE=$(list libdav1d_sources)
TWICE=$(list libdav1d_tmpl_sources)
[ -n "$ONCE" ] && [ -n "$TWICE" ] || die "no source lists in $DAV1D_SRC/src/meson.build"

# The sources in build/dav1d/src, with dav1d-zdos.patch: stack space
# instead of the red zone, where ZDOS interrupts write
SRC=$BUILD/src
stamp="$VERSION $(cksum <"$PORT/dav1d-zdos.patch")"
if [ "$(cat "$SRC/.stamp" 2>/dev/null)" != "$stamp" ]; then
    rm -rf "$SRC"
    mkdir -p "$SRC"
    cp -R "$DAV1D_SRC"/{include,src} "$SRC"/
    patch -s -d "$SRC" -p1 <"$PORT/dav1d-zdos.patch" || die "dav1d-zdos.patch doesn't apply"
    echo "$stamp" >"$SRC/.stamp"
fi
# AVX-512 never runs on ZDOS:
red=$(cd "$SRC/src/x86" && grep -lE '(rsp|rstk)(\+stack_offset)? *- *[0-9]' *.asm | grep -v avx512 || true)
[ -z "$red" ] || die "assembly using the red zone, to patch: $red"

mkdir -p "$BUILD"
FUNCS=$BUILD/dav1d.funcs
sed -n 's/^X(\(.*\))$/\1/p' "$PORT/exports.def" >"$FUNCS"

for arch in $(arches "$@"); do
    select_arch "$arch"
    echo "=== DAV1D.ZDL for $arch ==="
    obj=$BUILD/$arch
    rm -rf "$obj"
    mkdir -p "$obj"
    # x86: the assembly addresses tables absolutely; the one for
    # RISC-V needs the vector extension: C there
    x86=0 x86_64=0 arm64=0 rv=0 asm=0
    case $arch in
        x86) x86=1 ;;
        x86_64) x86=1 x86_64=1 asm=1 ;;
        arm64) arm64=1 asm=1 ;;
        riscv64) rv=1 ;;
    esac
    cat >"$obj/config.h" <<EOF
#pragma once
#define CONFIG_8BPC 1
#define CONFIG_16BPC 1
#define CONFIG_LOG 1
#define CONFIG_ASM_DEBUG 0
#define TRIM_DSP_FUNCTIONS 0
#define HAVE_ASM $asm
#define ARCH_X86 $x86
#define ARCH_X86_32 $((x86 - x86_64))
#define ARCH_X86_64 $x86_64
#define ARCH_AARCH64 $arm64
#define ARCH_ARM 0
#define ARCH_PPC64LE 0
#define ARCH_RISCV $rv
#define ARCH_RV32 0
#define ARCH_RV64 $rv
#define ARCH_LOONGARCH 0
#define ARCH_LOONGARCH32 0
#define ARCH_LOONGARCH64 0
#define ENDIANNESS_BIG 0
#define HAVE_AS_FUNC 0
#define HAVE_AS_ARCH_DIRECTIVE 0
#define HAVE_AS_ARCHEXT_DOTPROD_DIRECTIVE 0
#define HAVE_AS_ARCHEXT_I8MM_DIRECTIVE 0
#define HAVE_AS_ARCHEXT_SVE_DIRECTIVE 0
#define HAVE_AS_ARCHEXT_SVE2_DIRECTIVE 0
#define HAVE_DOTPROD 0
#define HAVE_I8MM 0
#define HAVE_SVE 0
#define HAVE_SVE2 0
#define PIC 3
#define HAVE_C11_GENERIC 1
#define HAVE_CLOCK_GETTIME 1
#define HAVE_POSIX_MEMALIGN 1
#define HAVE_MEMALIGN 0
#define HAVE_ALIGNED_ALLOC 0
#define HAVE_SIGACTION 0
#define HAVE_SYS_TYPES_H 1
#define HAVE_UNISTD_H 1
#define HAVE_IO_H 0
#define HAVE_DLSYM 0
#define HAVE_GETAUXVAL 0
#define HAVE_ELF_AUX_INFO 0
#define HAVE_PTHREAD_NP_H 0
#define HAVE_PTHREAD_GETAFFINITY_NP 0
#define HAVE_PTHREAD_SETAFFINITY_NP 0
#define HAVE_PTHREAD_SETNAME_NP 0
#define HAVE_PTHREAD_SET_NAME_NP 0
EOF
    echo "#define DAV1D_VERSION \"$VERSION\"" >"$obj/vcs_version.h"
    # config.asm stays empty: -D for nasm instead
    asmflags="-Dprivate_prefix=dav1d -DARCH_X86_64=1 -DARCH_X86_32=0 -DPIC=1 -DSTACK_ALIGNMENT=16 -DFORCE_VEX_ENCODING=0"
    : >"$obj/config.asm"

    inc="-I$obj -I$SRC -I$SRC/include -I$SRC/include/dav1d"
    flags="-O3 -std=c99 -DNDEBUG -D_GNU_SOURCE -ffast-math -fvisibility=hidden -ffunction-sections -fdata-sections -w"
    c="$ONCE" s=
    [ $asm = 1 ] && case $arch in
        x86_64)
            c="$c x86/cpu.c"
            s=$(cd "$SRC/src" && ls x86/*.asm | grep -v _common)
            ;;
        arm64)
            c="$c arm/cpu.c"
            s=$(cd "$SRC/src" && ls arm/64/*.S | grep -v '_tmpl\.S$\|/util\.S$\|sve')
            ;;
    esac
    {
        for f in $c; do echo "$CC $flags $inc -c $SRC/src/$f -o $obj/$(echo "${f%.c}" | tr / _).o"; done
        for f in $TWICE; do
            for bits in 8 16; do
                echo "$CC $flags -DBITDEPTH=$bits $inc -c $SRC/src/$f -o $obj/${f%.c}_$bits.o"
            done
        done
        for f in $s; do
            o=$obj/asm_$(echo "${f%.*}" | tr / _).o
            case $f in
                *.asm) echo "nasm -f elf64 -O2 $asmflags -I$obj/ -I$SRC/src/ -I$SRC/src/x86/ $SRC/src/$f -o $o" ;;
                *) echo "$CC $inc -c $SRC/src/$f -o $o" ;;
            esac
        done
    } >"$obj/commands"
    tr '\n' '\0' <"$obj/commands" | xargs -0 -n 1 -P "$(cpus)" sh -c >"$obj/make.log" 2>&1 ||
        die "compiling failed: $obj/make.log"
    $CC -O2 $VERSION_FLAGS -I"$PORT" -c "$PORT/dav1d_zdl.c" -o "$obj/zdl.o"
    $CC "$obj"/*.o -Wl,--gc-sections -o "$obj/DAV1D.ZDL"
    other=$(readelf -r --wide "$obj/DAV1D.elf" |
        awk '/^[0-9a-f]+ / && $3 !~ /_RELATIVE$/ { print $3 }' | sort -u)
    [ -z "$other" ] || die "DAV1D.ZDL has non-relative relocations: $other"
    $STUBS DAV1D "$FUNCS" "$obj/libdav1d.a"
    install_app "$obj/DAV1D.ZDL" LIBS_3RD
    install_file "$obj/libdav1d.a" "sdk-ports/lib/$arch"
done
mkdir -p "$ZIGDOS/build/sdk-ports/include/dav1d"
cp "$SRC"/include/dav1d/*.h "$ZIGDOS/build/sdk-ports/include/dav1d/"
