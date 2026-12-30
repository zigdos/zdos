#!/usr/bin/env bash
# Redis 7.2: REDIS.APP (the server; sentinel with --sentinel),
# REDISCLI.APP, REDISBNC.APP, C:\CONF\REDIS\REDIS.CFG and the service
# REDIS (off; its data in C:\DATA\REDIS). Redis's
# Makefiles build a copy of the sources (REDIS_SRC=...) per CPU in
# build/redis/<cpu>, patched with redis-zdos.patch.
#   build.sh [x86|x86_64|arm64|riscv64]...   (none: all)
source "$(dirname "$0")/../../common.sh"
PORT=$ZIGDOS/ports/databases/redis
REDIS_SRC=${REDIS_SRC:-$SRC_ROOT/redis}
BUILD=$ZIGDOS/build/redis
[ -f "$REDIS_SRC/src/server.c" ] || die "no Redis in $REDIS_SRC (REDIS_SRC=...)"

PATCHED=$(sed -n 's|^+++ b/||p' "$PORT/redis-zdos.patch")
# mkreleasehdr.sh asks git: not the zigdos tree's
export GIT_DIR=$BUILD/no-git
# The build ID:
SOURCE_DATE_EPOCH=$(date +%s)
export SOURCE_DATE_EPOCH

for arch in $(arches "$@"); do
    select_arch "$arch"
    tree=$BUILD/$arch

    # SOURCES
    # Times kept, the patched files fresh when changed:
    mkdir -p "$tree"
    excludes=(--exclude=/tests --exclude=/.github --exclude=/deps/jemalloc)
    for f in $PATCHED; do excludes+=(--exclude="/$f"); done
    (cd "$REDIS_SRC" && rsync -a "${excludes[@]}" ./ "$tree/")
    stale=0
    for f in $PATCHED; do
        if [ ! -f "$tree/$f" ] || [ "$REDIS_SRC/$f" -nt "$tree/$f" ] || [ "$PORT/redis-zdos.patch" -nt "$tree/$f" ]; then
            stale=1
        fi
    done
    if [ $stale = 1 ]; then
        for f in $PATCHED; do cp "$REDIS_SRC/$f" "$tree/$f"; done
        patch -s -d "$tree" -p1 <"$PORT/redis-zdos.patch" || die "redis-zdos.patch doesn't apply to $REDIS_SRC"
    fi

    # BUILD
    # libc's malloc, no TLS, no systemd; uname_S neither Linux nor a
    # BSD (Linux's flags are dropped by zdos-cc); -O2: no -flto.
    # hiredis without -Werror (the C library's #include_next):
    vars=(MALLOC=libc BUILD_TLS=no USE_SYSTEMD=no uname_S=ZDOS uname_M="$arch" OPTIMIZATION=-O2
        DEBUG= DEBUG_FLAGS= WARNINGS=-Wall CC="$CC" AR="$SDK/bin/zdos-ar" RANLIB="$SDK/bin/zdos-ranlib")
    echo "=== Redis for $arch ==="
    # New flags clean and rebuild the libraries in deps (errors
    # ignored there), so they are made once more on their own:
    make -C "$tree/src" "${vars[@]}" .make-prerequisites >/dev/null
    make -C "$tree/deps" -j"$(cpus)" "${vars[@]}" hiredis linenoise lua hdr_histogram fpconv >"$tree/deps.log" 2>&1 ||
        die "Redis's libraries failed for $arch: $tree/deps.log"
    make -C "$tree/src" -j"$(cpus)" "${vars[@]}" redis-server redis-cli redis-benchmark ||
        die "Redis failed for $arch"

    # INSTALL
    make_app "$tree/src/redis-server" "$tree/REDIS.APP"
    make_app "$tree/src/redis-cli" "$tree/REDISCLI.APP"
    make_app "$tree/src/redis-benchmark" "$tree/REDISBNC.APP"
    install_app "$tree/REDIS.APP" APPS_3RD
    install_app "$tree/REDISCLI.APP" APPS_3RD
    install_app "$tree/REDISBNC.APP" APPS_3RD
    install_app "$PORT/redis.cfg" CONF_3RD/REDIS REDIS.CFG
    add_service REDIS "the Redis server (settings in REDIS\\REDIS.CFG)" 'false -c C:\CONF\REDIS\REDIS.CFG'
done
# the database's folder (the image build makes it, empty):
mkdir -p "$ZIGDOS/build/DATA/REDIS"
rm -f "$ZIGDOS/build/DATA/REDIS/REDIS.CFG"
