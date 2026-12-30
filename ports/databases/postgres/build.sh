#!/usr/bin/env bash
# PostgreSQL: the server and its programs in C:\APPS, its files in
# C:\PROGRAMS\PostgreSQL, the service POSTGRES, libpq in sdk-ports.
#   build.sh [x86|x86_64|arm64|riscv64]...   (none: all)
# PG_SRC: PostgreSQL's sources, patched in build/postgres/src, built
# in build/postgres/ARCH.
source "$(dirname "$0")/../../common.sh"
PORT=$ZIGDOS/ports/databases/postgres
PG_SRC=${PG_SRC:-$SRC_ROOT/postgres}
BUILD=$ZIGDOS/build/postgres
STAGED=$BUILD/src
NM=${NM:-llvm-nm}
[ -f "$PG_SRC/configure" ] || die "no PostgreSQL in $PG_SRC (PG_SRC=...)"
command -v "$NM" >/dev/null || die "no $NM (NM=...): it lists the modules' functions"

# Version from configure (PACKAGE_VERSION='16.16'):
VERSION=$(sed -n "s/^PACKAGE_VERSION='\(.*\)'/\1/p" "$PG_SRC/configure")
[ -n "$VERSION" ] || die "no version in $PG_SRC/configure"

# SOURCES

# The tree with the patch and files/, re-made when they changed:
if [ ! -f "$STAGED/.zdos" ] || [ "$PORT/postgres-zdos.patch" -nt "$STAGED/.zdos" ] ||
    [ -n "$(find "$PORT/files" -newer "$STAGED/.zdos" -print -quit)" ]; then
    rm -rf "$STAGED"
    mkdir -p "$STAGED"
    (cd "$PG_SRC" && rsync -a --exclude=/.git ./ "$STAGED/")
    patch -s -d "$STAGED" -p1 <"$PORT/postgres-zdos.patch" || die "postgres-zdos.patch doesn't apply to $PG_SRC"
    rsync -a "$PORT/files/" "$STAGED/"
    touch "$STAGED/.zdos"
fi

# The parts ZDOS gets: the server and the modules linked into it
# (zdos_modules.c), libpq, the programs, the time zones
MODULES="src/pl/plpgsql/src src/backend/snowball src/backend/replication/pgoutput
    src/backend/replication/libpqwalreceiver src/backend/utils/mb/conversion_procs"
# zdos-cc by name:
export PATH=$SDK/bin:$PATH
PARTS="src/port src/common src/backend $MODULES src/interfaces/libpq src/fe_utils src/bin src/timezone"

for arch in $(arches "$@"); do
    select_arch "$arch"
    cflags="-O2"
    case $arch in
        # clang's 32-bit x86 code needs SSE2 for PostgreSQL's floats
        # (a Pentium 4 or newer)
        x86) host=i686-pc-zdos cflags="-O2 -msse2 -mfpmath=sse" ;;
        x86_64) host=x86_64-pc-zdos ;;
        arm64) host=aarch64-unknown-zdos ;;
        riscv64) host=riscv64-unknown-zdos ;;
    esac
    echo "=== PostgreSQL $VERSION for $arch ==="
    obj=$BUILD/$arch
    mkdir -p "$obj"
    if [ ! -f "$obj/config.status" ] || [ "$STAGED/.zdos" -nt "$obj/config.status" ]; then
        # No readline, OpenSSL, ICU or compression libraries: none
        # for ZDOS's C library yet
        (cd "$obj" && "$STAGED/configure" --host="$host" --build="$(sh "$STAGED/config/config.guess")" \
            --prefix=/PROGRAMS/PostgreSQL --bindir=/APPS --enable-depend --disable-nls \
            --without-readline --without-zlib --without-icu --without-openssl --without-lz4 \
            --without-zstd --without-ldap --without-gssapi --without-perl --without-python --without-tcl \
            CC="${CC#"$SDK/bin/"}" AR=zdos-ar RANLIB=zdos-ranlib CFLAGS="$cflags") \
            >"$obj/configure.log" 2>&1 || die "configure failed for $arch: build/postgres/$arch/configure.log"
    fi
    # The catalog's headers, made first (as the top Makefile does):
    make -C "$obj/src/backend" generated-headers >"$obj/make.log" 2>&1 ||
        die "the generated headers failed for $arch: build/postgres/$arch/make.log"
    for part in $PARTS; do
        make -C "$obj/$part" -j"$(cpus)" >>"$obj/make.log" 2>&1 ||
            die "$part failed for $arch: build/postgres/$arch/make.log"
    done

    # postgres again, with the modules and their table
    archives=$(cd "$obj" && find $MODULES -name 'lib*.a' | sort)
    (cd "$obj" && python3 "$PORT/builtin.py" "$NM" $archives) >"$obj/zdos_builtin.c"
    $CC $cflags -c "$obj/zdos_builtin.c" -o "$obj/zdos_builtin.o"
    rm -f "$obj/src/backend/postgres"
    make -C "$obj/src/backend" postgres \
        LIBS="$obj/zdos_builtin.o $(for a in $archives; do printf '%s ' "$obj/$a"; done)$obj/src/interfaces/libpq/libpq.a -lm" \
        >>"$obj/make.log" 2>&1 || die "linking postgres failed for $arch: build/postgres/$arch/make.log"

    # INSTALL

    rm -rf "$obj/stage"
    for part in src/backend $MODULES src/bin src/timezone src/interfaces/libpq; do
        make -C "$obj/$part" install DESTDIR="$obj/stage" ZIC=zic >>"$obj/install.log" 2>&1 ||
            die "installing $part failed for $arch: build/postgres/$arch/install.log"
    done
    rm -rf "$obj/apps"
    mkdir -p "$obj/apps"
    for f in "$obj"/stage/APPS/*; do
        make_app "$f" "$obj/apps/$(basename "$f").app"
        install_app "$obj/apps/$(basename "$f").app" APPS_3RD
    done
    for e in $EDITIONS; do
        mkdir -p "$ZIGDOS/build/$e/PROGRAMS/PostgreSQL"
        rsync -a --delete "$obj/stage/PROGRAMS/PostgreSQL/share/" "$ZIGDOS/build/$e/PROGRAMS/PostgreSQL/share/"
        echo "Copied to build/$e/PROGRAMS/PostgreSQL"
    done
    add_service POSTGRES "the PostgreSQL server (data in C:\\DATA\\PGSQL, made by initdb)" \
        "false -c -D C:\\DATA\\PGSQL -c logging_collector=on"
    # libpq and the parts of the server it takes (-lpq, then
    # -lpgcommon_shlib and -lpgport_shlib):
    install_file "$obj/src/interfaces/libpq/libpq.a" "sdk-ports/lib/$arch"
    install_file "$obj/src/common/libpgcommon_shlib.a" "sdk-ports/lib/$arch"
    install_file "$obj/src/port/libpgport_shlib.a" "sdk-ports/lib/$arch"
    for h in libpq-fe.h libpq-events.h; do
        install_file "$obj/stage/PROGRAMS/PostgreSQL/include/$h" sdk-ports/include
    done
    install_file "$STAGED/src/include/postgres_ext.h" sdk-ports/include
    install_file "$obj/src/include/pg_config_ext.h" sdk-ports/include
    # the build's settings (PG_VERSION_NUM ...), this CPU's:
    install_file "$obj/src/include/pg_config.h" "sdk-ports/include/$arch"
done
