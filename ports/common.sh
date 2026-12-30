# Shared by ports/*/*/build.sh. Written for bash 3.2 too (macOS).
set -euo pipefail

ZIGDOS=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SDK=$ZIGDOS/sdk
SRC_ROOT=${ZDOS_PORTS_SRC:-$(dirname "$ZIGDOS")}

die() {
    echo "$(basename "$0"): $*" >&2
    exit 1
}

# The arguments, or all four:
arches() {
    if [ $# -eq 0 ]; then
        echo x86 x86_64 arm64 riscv64
    else
        for a in "$@"; do
            case $a in
                x86 | x86_64 | arm64 | riscv64) echo "$a" ;;
                *) die "unknown architecture $a (x86, x86_64, arm64, riscv64)" ;;
            esac
        done
    fi
}

# Arguments of install-zdos.sh: CPUs (x86_64) and single editions
# (metal-x86_64), none: all. Sets ARCHS; select_arch then gives only
# the editions asked for.
#   CPUS="x86 x86_64" before it: the CPUs the app has. If none of them
#     is asked for: exit status 90, which install-apps.sh skips.
#   other_argument WORD, defined by the script: takes other words.
#   --rebuild: rebuild builds in any case.
ONLY= REBUILD=
targets() {
    local a cpu editions cpus=${CPUS:-x86 x86_64 arm64 riscv64} lacking=
    ARCHS= ONLY=
    for a in "$@"; do
        case $a in
            --rebuild)
                REBUILD=yes
                continue
                ;;
            x86 | bios-x86) cpu=x86 editions=bios-x86 ;;
            x86_64 | arm64 | riscv64) cpu=$a editions="uefi-$a metal-$a" ;;
            uefi-x86_64 | uefi-arm64 | uefi-riscv64 | metal-x86_64 | metal-arm64 | metal-riscv64)
                cpu=${a#*-} editions=$a
                ;;
            *)
                other_argument "$a"
                continue
                ;;
        esac
        case " $cpus " in
            *" $cpu "*) ;;
            *)
                lacking="$lacking $a"
                continue
                ;;
        esac
        case " $ARCHS " in *" $cpu "*) ;; *) ARCHS="$ARCHS $cpu" ;; esac
        ONLY="$ONLY $editions"
    done
    [ -z "$lacking" ] || echo "Not made for$lacking"
    if [ -z "$ARCHS" ]; then
        [ -z "$lacking" ] || exit 90
        ARCHS=$cpus
    fi
}
other_argument() {
    die "unknown argument $1 (x86, x86_64, arm64, riscv64, or an edition: bios-x86, uefi-x86_64, metal-x86_64 ...)"
}

# rebuild FILE COMMAND...: runs the command in $HERE, the app's folder,
# if a source there or in USES (more files and folders) is newer than
# FILE, which it builds. Docs and ZDOS don't count.
USES=
rebuild() {
    local file=$1 start dir
    shift
    if [ -z "$REBUILD" ] && [ -f "$file" ]; then
        if [ -z "$(for dir in "$HERE" $USES; do
            find "$dir" \( -type d \( -path "$dir/build" -o -path "$dir/dist" -o -path "$dir/docs" -o -path "$dir/tests" -o -name '.?*' -o -name zig-out \) -prune \) -o \
                -type f ! -name '*.md' ! -name '*install-*.sh' ! -name 'LICENSE*' -newer "$file" -print
        done)" ]; then
            return
        fi
    fi
    # Its date: when the build began, also if nothing in it changed
    start=$(date +%Y%m%d%H%M.%S)
    (cd "$HERE" && "$@")
    touch -t "$start" "$file"
}

# For short file names (zdos-cc):
export ZDOS_SOURCE_ROOTS=$SRC_ROOT:$ZIGDOS

ZDOS_CC=$SDK/bin/zdos-cc
ZDOS_STUBS=$SDK/bin/zdos-stubs

# EDITIONS (a program runs on the UEFI and metal edition of its CPU
# alike), CC and STUBS (STUBS NAME LIST libNAME.a) for an architecture.
select_arch() {
    local e all
    case $1 in
        x86) EDITIONS="bios-x86" ;;
        x86_64) EDITIONS="uefi-x86_64 metal-x86_64" ;;
        arm64) EDITIONS="uefi-arm64 metal-arm64" ;;
        riscv64) EDITIONS="uefi-riscv64 metal-riscv64" ;;
    esac
    if [ -n "$ONLY" ]; then
        all=$EDITIONS EDITIONS=
        for e in $all; do
            case " $ONLY " in *" $e "*) EDITIONS="$EDITIONS $e" ;; esac
        done
    fi
    CC="$ZDOS_CC --arch=$1"
    STUBS="$ZDOS_STUBS --arch=$1"
}

# Where they differ, keeping times, so make rebuilds only what changed.
sync_files() {
    mkdir -p "$2"
    for f in "$1"/*; do
        [ -f "$f" ] || continue
        cmp -s "$f" "$2/$(basename "$f")" 2>/dev/null || cp -p "$f" "$2/"
    done
}

# ELF -> the flat .APP ZDOS loads
make_app() {
    "$ZDOS_CC" --app "$1" "$2"
}

# install_file <file> <folder under build/> [<name>], if it differs
install_file() {
    local to=$2/${3:-$(basename "$1")}
    [ -f "$1" ] || die "no $1"
    if ! cmp -s "$1" "$ZIGDOS/build/$to"; then
        mkdir -p "$ZIGDOS/build/$2"
        cp "$1" "$ZIGDOS/build/$to"
        echo "Copied to build/$to"
    fi
    # Programs may run, whatever made them:
    case ${to,,} in *.app) chmod +x "$ZIGDOS/build/$to" ;; esac
}

# install_app <file> APPS_3RD|GAMES [<name>]: into each edition's folder.
install_app() {
    local e
    for e in $EDITIONS; do
        install_file "$1" "$e/$2" ${3:+"$3"}
    done
}

# A service in SERVICES.CFG (after select_arch; merged into
# \CONF\SERVICES.CFG by the image build): add_service NAME ABOUT LINE,
# ABOUT Settings' text ("the Redis server"), LINE after NAME=
# ("false -c C:\CONF\REDIS\REDIS.CFG"); its earlier lines replaced
add_service() {
    local e f
    for e in $EDITIONS; do
        f="$ZIGDOS/build/$e/CONF_3RD/SERVICES.CFG"
        mkdir -p "$(dirname "$f")"
        touch "$f"
        grep -v -i -e "^# $1:" -e "^$1=" "$f" >"$f.new" || true
        printf '# %s: %s:\n%s=%s\n' "$1" "$2" "$1" "$3" >>"$f.new"
        mv "$f.new" "$f"
    done
}

# The menu's shortcut (after select_arch; merged into C:\SYSTEM\Menu
# by the image build): shortcut FOLDER NAME TARGET [ICON [LINE...]],
# FOLDER under Programs ("" Programs itself), ICON its picture's C:\
# path ("" none), LINEs more keys (Args=..., CloseOnExit=yes)
shortcut() {
    local e dir
    for e in $EDITIONS; do
        dir="$ZIGDOS/build/$e/MENU_3RD/Programs${1:+/$1}"
        mkdir -p "$dir"
        {
            printf '[Shortcut]\nName=%s\nTarget=%s\n' "$2" "$3"
            [ -z "${4:-}" ] || printf 'Icon=%s\n' "$4"
            [ $# -lt 5 ] || printf '%s\n' "${@:5}"
        } >"$dir/$2.LNT"
    done
}

# A picture for a shortcut's Icon= from a program's .ico (or a .png):
#   icon_png SOURCE <file under build/>
icon_png() {
    mkdir -p "$(dirname "$ZIGDOS/build/$2")"
    python3 "$ZIGDOS/tools/ico2png.py" "$1" "$ZIGDOS/build/$2" || die "no picture from $1"
}

# For make -j.
cpus() {
    getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4
}

# Another port built for $arch if missing (after select_arch):
#   need_port PORT STUBS.a [LIB.ZDL]   e.g. media/x264 libx264.a X264.ZDL
need_port() {
    local e build=
    [ -f "$ZIGDOS/build/sdk-ports/lib/$arch/$2" ] || build=1
    for e in ${3:+$EDITIONS}; do
        [ -f "$ZIGDOS/build/$e/LIBS_3RD/$3" ] || build=1
    done
    [ -z "$build" ] || "$ZIGDOS/ports/$1/build.sh" "$arch" ||
        die "ports/$1/build.sh $arch failed"
}

[ -f "$SDK/src/zdos.h" ] || die "zdos SDK not found in $SDK"
