#!/usr/bin/env bash
# Go for ZDOS: a host Go for GOOS=zdos (build/golang/goroot/bin/go),
# and go.app, gofmt.app in C:\APPS with the tree in C:\PROGRAMS\GO.
#   build.sh [x86|x86_64|arm64|riscv64]...   (none: all)
# GO_SRC: Go 1.27.4 sources; GOROOT_BOOTSTRAP: host Go (else PATH).
source "$(dirname "$0")/../../common.sh"
PORT=$ZIGDOS/ports/coding/golang
GO_SRC=${GO_SRC:-$SRC_ROOT/goroot}
BUILD=$ZIGDOS/build/golang
TREE=$BUILD/goroot
[ -f "$GO_SRC/src/make.bash" ] || die "no Go in $GO_SRC (GO_SRC=...)"
WANT=go1.27.4
[ "$(head -1 "$GO_SRC/VERSION")" = $WANT ] || die "golang-zdos.patch is for $WANT, $GO_SRC has $(head -1 "$GO_SRC/VERSION")"

# SOURCES

# Copy with times kept; re-patch when anything changed:
PATCHED=$(sed -n 's|^+++ b/||p' "$PORT/golang-zdos.patch")
mkdir -p "$TREE"
excludes=(--exclude=/bin --exclude=/pkg)
for f in $PATCHED; do excludes+=(--exclude="/$f"); done
(cd "$GO_SRC" && rsync -a "${excludes[@]}" ./ "$TREE/")
stale=0
for f in $PATCHED; do
    if [ ! -f "$TREE/$f" ] || [ "$GO_SRC/$f" -nt "$TREE/$f" ] || [ "$PORT/golang-zdos.patch" -nt "$TREE/$f" ]; then stale=1; fi
done
if [ $stale = 1 ]; then
    for f in $PATCHED; do cp -p "$GO_SRC/$f" "$TREE/$f"; done
    patch -s -d "$TREE" -p1 <"$PORT/golang-zdos.patch" || die "golang-zdos.patch doesn't apply to $GO_SRC"
fi
rsync -a "$PORT/files/" "$TREE/"
boot=${GOROOT_BOOTSTRAP:-$(go env GOROOT 2>/dev/null || true)}
[ -n "$boot" ] || die "no Go on this computer to build with (GOROOT_BOOTSTRAP=...)"

# ZDOS function tables from abi.zig (replaced only when changed):
api=$TREE/src/internal/runtime/zdos/api.go
python3 -I "$PORT/genapi.py" "$ZIGDOS/src/kernel/abi.zig" | "$boot/bin/gofmt" >"$api.new" || die "genapi.py failed"
if cmp -s "$api.new" "$api"; then rm "$api.new"; else mv "$api.new" "$api"; fi

# GO FOR THIS COMPUTER

# Rebuild when a source is newer than bin/go:
GO=$TREE/bin/go
if [ ! -x "$GO" ] || [ -n "$(find "$TREE/src" -newer "$GO" -type f -print -quit)" ]; then
    echo "=== Go for this computer (with $boot) ==="
    (cd "$TREE/src" && GOROOT_BOOTSTRAP=$boot GOTOOLCHAIN=local ./make.bash >"$BUILD/make.log" 2>&1) ||
        die "make.bash failed: build/golang/make.log"
fi
export GOTOOLCHAIN=local GOOS=zdos CGO_ENABLED=0 GOFLAGS=
unset GOROOT GOPATH

# x/sys/unix for modules: the ZDOS syscall names:
names=$TREE/lib/zdosmod/golang.org/x/sys/unix/names_zdos.go
(cd "$PORT/genunix" && GOOS= GOARCH= "$GO" build -o "$BUILD/genunix" .) || die "genunix failed"
GOARCH=amd64 GOROOT=$TREE "$BUILD/genunix" >"$names.new" || die "genunix failed"
"$TREE/bin/gofmt" -w "$names.new" && mv "$names.new" "$names"

# GO FOR ZDOS

for arch in $(arches "$@"); do
    select_arch "$arch"
    case $arch in
        x86) goarch=386 ;;
        x86_64) goarch=amd64 ;;
        *) goarch=$arch ;;
    esac
    echo "=== Go for $arch ==="
    D=$BUILD/$arch/GO
    rm -rf "$D"
    mkdir -p "$D/bin" "$D/pkg/tool/zdos_$goarch" "$D/lib/time"
    build() { GOARCH=$goarch "$GO" build -trimpath -ldflags=-s -o "$1" "$2" || die "$2 for $arch failed"; }
    build "$D/bin/go.app" cmd/go
    build "$D/bin/gofmt.app" cmd/gofmt
    for t in compile link asm cover vet; do build "$D/pkg/tool/zdos_$goarch/$t.app" cmd/$t; done
    cp "$TREE/VERSION" "$TREE/go.env" "$TREE/LICENSE" "$D/"
    cp -r "$TREE/pkg/include" "$D/pkg/"
    cp "$TREE/lib/time/zoneinfo.zip" "$D/lib/time/"
    cp -r "$TREE/lib/zdosmod" "$D/lib/"
    # Library sources: no tests, testdata, or cmd/ but its go.mod, go.sum:
    (cd "$TREE" && find src -name testdata -prune -o -path src/cmd -prune -o -type f \
        \( -name '*.go' -o -name '*.s' -o -name '*.h' -o -name go.mod -o -name go.sum -o -name modules.txt \
        -o -name '*.txt' -o -name '*.bin' -o -name '*.fipsinfo' -o -name '*.html' -o -name '*.js' -o -name '*.css' \
        -o -path '*static*' \) ! -name '*_test.go' -print | cpio -pdm --quiet "$D")
    mkdir -p "$D/src/cmd"
    cp "$TREE/src/cmd/go.mod" "$TREE/src/cmd/go.sum" "$D/src/cmd/"

    # INSTALL

    for e in $EDITIONS; do
        mkdir -p "$ZIGDOS/build/$e/PROGRAMS/GO"
        rsync -a --delete --delete-excluded --exclude=/bin "$D/" "$ZIGDOS/build/$e/PROGRAMS/GO/"
        echo "Copied to build/$e/PROGRAMS/GO"
    done
    install_app "$D/bin/go.app" APPS_3RD
    install_app "$D/bin/gofmt.app" APPS_3RD
done
