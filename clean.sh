#!/usr/bin/env bash
# clean.sh                  the sizes; nothing is removed
# clean.sh LEVEL...
#   tests                   what the tests left in build/
#   ports [NAME...]         work folders of ports, all or those named;
#                           the installed ports stay
#   images                  the disk images
#   cache                   the Zig cache
#   all                     all of these, and dist/
#   everything              build/ with the installed ports, and all
#                           of the above; asks first
set -euo pipefail
shopt -s nullglob
cd "$(dirname "${BASH_SOURCE[0]}")"

usage() {
    sed -n '2,11s/^# \{0,1\}//p' "${BASH_SOURCE[0]}"
    exit 1
}

# LEVELS
# Each adds what it removes to paths
tests() {
    paths+=(build/*-tests build/*-tests-* build/test-system build/run-all build/run-all-* build/rec-test build/rec-test-*)
}

# Each port works in build/<its name>, ffmpeg264 in build/ffmpeg.
# Python keeps what python-packages and the tests use
ports() {
    local p names=("$@") f
    [ $# -gt 0 ] || for p in ports/*/*/; do names+=("$(basename "$p")"); done
    for p in "${names[@]}"; do
        case $p in */* | .*) p= ;; esac
        [ -n "$p" ] && [ -n "$(echo ports/*/"$p"/)" ] || { echo "No such port"; exit 1; }
        case $p in
            ffmpeg264) ;;
            python) for f in build/python/*; do case $f in */host | */wheels) ;; *) paths+=("$f") ;; esac done ;;
            *) [ ! -d "build/$p" ] || paths+=("build/$p") ;;
        esac
    done
}

images() {
    paths+=(build/*/system.img build/*/floppy.img)
    [ ! -d build/test-disks ] || paths+=(build/test-disks)
}

cache() {
    [ ! -d .zig-cache ] || paths+=(.zig-cache)
}

all() {
    tests
    ports
    images
    cache
    [ ! -d dist ] || paths+=(dist)
}

everything() {
    [ ! -d build ] || paths+=(build)
    cache
    [ ! -d dist ] || paths+=(dist)
}

size() {
    [ $# -gt 0 ] || { echo 0; return; }
    # Some may be missing:
    { du -scm "$@" 2>/dev/null || true; } | awk 'END { print $1 }'
}

# SIZES
if [ $# -eq 0 ]; then
    for level in tests ports images cache all everything; do
        paths=()
        $level
        printf '%-11s %7s MB\n' $level "$(size ${paths[@]+"${paths[@]}"})"
    done
    exit 0
fi

# REMOVING
paths=()
while [ $# -gt 0 ]; do
    level=$1
    shift
    case $level in
        tests | images | cache | all) $level ;;
        ports)
            names=()
            while [ $# -gt 0 ]; do
                case $1 in tests | images | cache | all | everything) break ;; esac
                names+=("$1")
                shift
            done
            ports ${names[@]+"${names[@]}"}
            ;;
        everything)
            echo "The installed ports, the games, and zfs.img go too: they must be made again."
            read -r -p "Remove all of build/? (y/N) " answer || answer=
            case $answer in y | Y) everything ;; *) exit 1 ;; esac
            ;;
        *) usage ;;
    esac
done
[ ${#paths[@]} -gt 0 ] || { echo "Nothing to remove"; exit 0; }
mb=$(size "${paths[@]}")
# Go's module cache is read-only:
[ ! -d build/golang/gopath ] || chmod -R u+w build/golang/gopath
rm -rf "${paths[@]}"
echo "$mb MB removed"
