#!/usr/bin/env bash
# Git: git.app and the programs clones run in C:\APPS, helpers and
# templates in C:\PROGRAMS\Git.
#   build.sh [x86|x86_64|arm64|riscv64]...   (none: all)
# GIT_SRC: Git sources, patched in build/git/src, built in
# build/git/ARCH (libcurl first if missing).
source "$(dirname "$0")/../../common.sh"
PORT=$ZIGDOS/ports/coding/git
GIT_SRC=${GIT_SRC:-$SRC_ROOT/git}
BUILD=$ZIGDOS/build/git
STAGED=$BUILD/src
[ -f "$GIT_SRC/git.c" ] || die "no Git in $GIT_SRC (GIT_SRC=...)"

# Version from GIT-VERSION-GEN (DEF_VER=v2.98.0):
VERSION=$(sed -n 's/^DEF_VER=v//p' "$GIT_SRC/GIT-VERSION-GEN")
IFS=. read -r MAJOR MINOR PATCH <<<"$VERSION"
[ -n "$PATCH" ] || die "no version in $GIT_SRC/GIT-VERSION-GEN"

# SOURCES

# Copy with times kept; re-patch when anything changed:
PATCHED=$(sed -n 's|^+++ b/||p' "$PORT/git-zdos.patch")
mkdir -p "$STAGED"
excludes=(--exclude=/.git)
for f in $PATCHED; do excludes+=(--exclude="/$f"); done
(cd "$GIT_SRC" && rsync -a "${excludes[@]}" ./ "$STAGED/")
stale=0
for f in $PATCHED; do
    if [ ! -f "$STAGED/$f" ] || [ "$GIT_SRC/$f" -nt "$STAGED/$f" ] || [ "$PORT/git-zdos.patch" -nt "$STAGED/$f" ]; then stale=1; fi
done
if [ $stale = 1 ]; then
    for f in $PATCHED; do cp -p "$GIT_SRC/$f" "$STAGED/$f"; done
    patch -s -d "$STAGED" -p1 <"$PORT/git-zdos.patch" || die "git-zdos.patch doesn't apply to $GIT_SRC"
fi

for arch in $(arches "$@"); do
    select_arch "$arch"
    [ -f "$ZIGDOS/build/sdk-ports/lib/$arch/libcurl.a" ] || "$ZIGDOS/ports/libs/curl/build.sh" "$arch"
    echo "=== Git $VERSION for $arch ==="
    obj=$BUILD/$arch
    tree=$obj/src
    mkdir -p "$tree"
    rsync -a "$STAGED/" "$tree/"
    $CC -O2 -DZDOS_GIT_MAJOR="$MAJOR" -DZDOS_GIT_MINOR="$MINOR" -DZDOS_GIT_PATCH="$PATCH" \
        -c "$PORT/version.c" -o "$obj/version.o" || die "version.c failed"
    {
        cat "$PORT/config.mak"
        printf 'CC = %s\nAR = %s\nEXTLIBS += %s\n' "$CC" "$SDK/bin/zdos-ar" "$obj/version.o"
    } >"$tree/config.mak"
    # Else config.mak.uname takes the host settings:
    uname=(uname_S=ZDOS uname_O=ZDOS uname_R=0 uname_V=0 uname_M="$arch" uname_P="$arch")
    make -C "$tree" -j"$(cpus)" "${uname[@]}" all >"$obj/make.log" 2>&1 ||
        die "Git failed for $arch: build/git/$arch/make.log"
    rm -rf "$obj/stage"
    make -C "$tree" "${uname[@]}" DESTDIR="$obj/stage" install >"$obj/install.log" 2>&1 ||
        die "Git's install failed for $arch: build/git/$arch/install.log"

    # INSTALL

    # Perl script; no Perl:
    rm -f "$obj/stage/APPS/git-cvsserver"
    for e in $EDITIONS; do
        mkdir -p "$ZIGDOS/build/$e/PROGRAMS/Git"
        rsync -a --delete "$obj/stage/PROGRAMS/Git/" "$ZIGDOS/build/$e/PROGRAMS/Git/"
        echo "Copied to build/$e/PROGRAMS/Git"
    done
    # -L: copies of the programs Git links to git.app:
    for f in "$obj"/stage/APPS/*.app; do
        cp -L "$f" "$obj/$(basename "$f")"
        install_app "$obj/$(basename "$f")" APPS_3RD
    done
done
