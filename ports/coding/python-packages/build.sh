#!/usr/bin/env bash
# Python packages with compiled parts and the pure ones they need.
# Installed in: C:\LIBS\PYTHON\lib\python3.14\site-packages.
# Their wheels for ZDOS: ports/coding/python/wheel.sh makes them,
# build/python/wheels/<CPU> keeps them.
#   build.sh [x86|x86_64|arm64|riscv64]...   (none: all)
# Sources in $ZDOS_PORTS_SRC/python-packages (sdists; pure packages as
# wheels), fetched from PyPI when missing.
# patches/<project>.patch fits its sdist.
source "$(dirname "$0")/../../common.sh"
PORT=$ZIGDOS/ports/coding/python-packages
PY_BUILD=$ZIGDOS/build/python
BUILD=$ZIGDOS/build/python-packages
SRC=$SRC_ROOT/python-packages

# MODULES

# Compiled: project==version
COMPILED=(
    markupsafe==3.0.4
    psycopg-c==3.3.11
    psycopg2==2.9.13
    asyncpg==0.32.0
    aiohttp==3.14.5
    multidict==7.3.0
    yarl==1.25.1
    frozenlist==1.8.0
    propcache==0.5.4
    httptools==0.9.0
    websockets==17.4
    tornado==6.6.2
    sqlalchemy==2.1.10
    greenlet==3.5.6
    cffi==2.1.1
    msgpack==1.2.4
    simplejson==4.3.0
    ujson==6.1.0
    pyyaml==6.0.5
    ruamel.yaml.clib==0.2.15
    regex==2026.12.19
    charset_normalizer==3.5.3
    wrapt==2.5.2
    coverage==7.18.0
    brotli==1.2.1
    lz4==4.4.5
    zstandard==0.26.0
    xxhash==4.1.0
    pycryptodome==4.8.0
    pillow==13.0.0
    hiredis==3.5.0
    pymongo==4.20.3
    numpy==2.5.5
    pandas==3.1.2
    contourpy==1.4.0
    kiwisolver==1.5.1
    matplotlib==3.11.2
    pydantic-core==2.50.5
    orjson==3.13.0
)
# Pure: what they need (one pip resolution of them all) and what is
# commonly used with them:
PURE=(
    psycopg==3.3.11
    typing_extensions==4.16.0
    aiohappyeyeballs==2.7.1
    aiosignal==1.4.0
    attrs==26.1.0
    idna==3.22
    pycparser==3.12
    ruamel.yaml==0.19.1
    click==8.5.1
    h11==0.16.0
    uvicorn==0.58.0
    anyio==4.16.0
    pyserial==3.5
    redis==8.2.1
    dnspython==2.9.2
    motor==3.7.1
    python_dateutil==4.0.0
    cycler==0.12.1
    pyparsing==3.3.4
    packaging==26.4
    fonttools==4.69.1
    pydantic==2.14.4
    annotated_types==0.8.0
    typing_inspection==0.4.5
    starlette==1.11.2
    fastapi==0.168.4
    annotated_doc==0.0.7
    opentelemetry_api==1.46.2
    httpx==0.29.0
    httpcore==1.0.9
    certifi==2026.11.20
    requests==2.34.2
    urllib3==2.8.1
    beautifulsoup4==4.15.0
    soupsieve==4.1.6
    jinja2==3.1.6
    flask==3.1.3
    werkzeug==3.1.9
    itsdangerous==2.2.0
    blinker==1.9.0
    six==1.17.0
    pytz==2026.6
    rich==15.0.0
    markdown_it_py==4.4.0
    mdurl==0.1.2
    pygments==2.21.1
    tqdm==4.70.2
    python_dotenv==1.2.4
    pyjwt==2.15.1
    openpyxl==3.1.5
    et_xmlfile==2.0.0
    pytest==9.2.0
    pluggy==1.7.0
    iniconfig==2.3.1
    boto3==1.45.7
    botocore==1.45.7
    s3transfer==0.19.5
    jmespath==1.1.0
)

# Flags of a project (WHEEL_CFLAGS, WHEEL_LDFLAGS, WHEEL_BUILD_ARGS, PATH):
flags() {
    WHEEL_CFLAGS= WHEEL_LDFLAGS= WHEEL_BUILD_ARGS= PATH=$BASE_PATH
    case $1 in
        psycopg-c | psycopg2)
            # libpq (ports/databases/postgres) through a pg_config:
            WHEEL_LDFLAGS="-lpgcommon_shlib -lpgport_shlib" PATH=$BUILD/bin/$arch:$BASE_PATH
            ;;
        asyncpg)
            # the byte order its hton.h looks for:
            WHEEL_CFLAGS="-include endian.h"
            ;;
        xxhash)
            # x86 (BIOS edition CPUs): SSE2 at most; x86_64: AVX2 where
            # the processor has it (ZDOS keeps no AVX-512 state):
            [ "$arch" = x86 ] && WHEEL_CFLAGS="-DXXH_DISPATCH_AVX2=0 -DXXH_DISPATCH_AVX512=0"
            [ "$arch" = x86_64 ] && WHEEL_CFLAGS="-DXXH_DISPATCH_AVX512=0"
            ;;
        pillow)
            # libjpeg, zlib, libpng, WebP (build/sdk-ports), FreeType
            # (the FREETYPE.ZDL stubs, which zdos-cc keeps); not those of
            # the build machine:
            WHEEL_CFLAGS="-I$ZIGDOS/build/sdk-ports/include -I$ZIGDOS/sdk/include/freetype2"
            WHEEL_LDFLAGS="-L${ZDOS_SDK_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/zdos-sdk}/$arch/zdos"
            WHEEL_BUILD_ARGS="-C platform-guessing=disable"
            ;;
        matplotlib)
            # FreeType: the ZDOS one (freetype2.pc above), not a download:
            WHEEL_BUILD_ARGS="-Csetup-args=-Dsystem-freetype=true -Csetup-args=-Db_lto=false"
            ;;
        numpy)
            # its own LAPACK, no BLAS; x86_64: SIMD chosen at run time
            # as the processor and ZDOS allow (AVX2, not AVX-512), the
            # others the baseline CPU only:
            WHEEL_BUILD_ARGS="-Csetup-args=-Dallow-noblas=true -Csetup-args=-Ddisable-svml=true
                -Csetup-args=-Ddisable-highway=true"
            [ "$arch" != x86_64 ] && WHEEL_BUILD_ARGS="$WHEEL_BUILD_ARGS -Csetup-args=-Dcpu-dispatch=none"
            # x86: no SIMD at all, as the BIOS edition CPUs:
            [ "$arch" = x86 ] && WHEEL_BUILD_ARGS="$WHEEL_BUILD_ARGS -Csetup-args=-Dcpu-baseline=none"
            ;;
    esac
    export WHEEL_CFLAGS WHEEL_LDFLAGS WHEEL_BUILD_ARGS PATH
}

# SOURCES

mkdir -p "$SRC"
fetch() { # project==version [pure]: its sdist, or for pure its wheel, in $SRC
    local name=${1%%==*} version=${1##*==} norm f how
    norm=$(echo "$name" | tr '.-' '__' | tr '[:upper:]' '[:lower:]')
    found() {
        for f in "$SRC/$norm-$version"* "$SRC/$name-$version"*; do
            case ${2:-}:$f in
                pure:*.whl | :*.tar.gz | :*.zip) echo "$f"; return 0 ;;
            esac
        done
        return 1
    }
    found "$1" "${2:-}" && return
    how=(--no-binary :all:)
    [ "${2:-}" = pure ] && how=(--only-binary :all: --python-version 3.14 --platform any)
    "$PY_BUILD/wheel-env/bin/python" -m pip download -q --no-deps "${how[@]}" -d "$SRC" "$1" >&2 ||
        die "can't fetch $1 from PyPI"
    found "$1" "${2:-}" || die "no $1 in $SRC"
}

BASE_PATH=$PATH
for arch in $(arches "$@"); do
    select_arch "$arch"
    [ -f "$PY_BUILD/$arch/pybuilddir.txt" ] || die "no Python for $arch: ports/coding/python/build.sh $arch"
    need_port databases/postgres libpq.a
    need_port graphics/libjpeg libjpeg.a
    out=$PY_BUILD/wheels/$arch
    mkdir -p "$out" "$BUILD/bin/$arch"
    # pg_config for libpq users: build/sdk-ports of this CPU (of the
    # server headers only libpq/libpq-fs.h, for psycopg2):
    mkdir -p "$BUILD/server/libpq"
    cp "${PG_SRC:-$SRC_ROOT/postgres}/src/include/libpq/libpq-fs.h" "$BUILD/server/libpq/" ||
        die "no PostgreSQL sources (PG_SRC=...)"
    printf '#!/bin/sh\ncase $1 in\n--includedir) echo %s ;;\n--includedir-server) echo %s ;;\n--libdir) echo %s ;;\n--version) echo "PostgreSQL 16" ;;\nesac\n' \
        "$ZIGDOS/build/sdk-ports/include" "$BUILD/server" "$ZIGDOS/build/sdk-ports/lib/$arch" >"$BUILD/bin/$arch/pg_config"
    chmod +x "$BUILD/bin/$arch/pg_config"
    # FreeType for pkg-config: the FREETYPE.ZDL headers and the stubs
    # zdos-cc keeps (its libtool version, that of FreeType 2.15):
    mkdir -p "$ZIGDOS/build/sdk-ports/lib/$arch/pkgconfig"
    printf 'Name: FreeType 2\nDescription: FREETYPE.ZDL\nVersion: 26.2.20\nCflags: -I%s\nLibs: -L%s -lfreetype\n' \
        "$ZIGDOS/sdk/include/freetype2" "${ZDOS_SDK_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/zdos-sdk}/$arch/zdos" \
        >"$ZIGDOS/build/sdk-ports/lib/$arch/pkgconfig/freetype2.pc"

    # WHEELS

    for m in "${COMPILED[@]}"; do
        name=${m%%==*} version=${m##*==}
        norm=$(echo "$name" | tr '.-' '__' | tr '[:upper:]' '[:lower:]')
        if ls "$out/$norm-$version-"*.whl >/dev/null 2>&1; then continue; fi
        sdist=$(fetch "$m")
        tree=$BUILD/src/$norm-$version
        rm -rf "$tree" "$BUILD/src/unpack"
        mkdir -p "$BUILD/src/unpack"
        case $sdist in
            *.zip) (cd "$BUILD/src/unpack" && unzip -q "$sdist") ;;
            *) tar -xf "$sdist" -C "$BUILD/src/unpack" ;;
        esac
        mv "$BUILD/src/unpack"/* "$tree"
        if [ -f "$PORT/patches/$name.patch" ]; then
            patch -s -d "$tree" -p1 <"$PORT/patches/$name.patch" || die "patches/$name.patch doesn't fit $sdist"
        fi
        flags "$name"
        "$ZIGDOS/ports/coding/python/wheel.sh" --arch="$arch" --out="$out" "$tree"
    done
    PATH=$BASE_PATH
    for m in "${PURE[@]}"; do
        whl=$(fetch "$m" pure)
        cp -p "$whl" "$out/"
    done

    # INSTALL

    # Unpacked into site-packages with .pyc files (named as on ZDOS):
    site=$BUILD/$arch/site-packages
    rm -rf "$BUILD/$arch"
    mkdir -p "$site"
    for m in "${COMPILED[@]}" "${PURE[@]}"; do
        norm=$(echo "${m%%==*}" | tr '.-' '__' | tr '[:upper:]' '[:lower:]')
        (cd "$site" && unzip -qo "$(ls "$out/$norm-${m##*==}-"*.whl | sed -n 1p)")
    done
    sed -i "s|$ZIGDOS/||g" "$site/numpy/__config__.py" "$site/contourpy/util/_build_config.py"
    "$PY_BUILD/host/bin/python3.14" -I - "$BUILD/$arch" "$site" <<'PY' || die "compiling the packages failed"
import os, py_compile, sys
root, top = sys.argv[1:3]
mode = py_compile.PycInvalidationMode.UNCHECKED_HASH
for d, _, fs in os.walk(top):
    for f in fs:
        if f.endswith('.py'):
            src = os.path.join(d, f)
            name = 'C:\\LIBS\\PYTHON\\lib\\python3.14\\' + os.path.relpath(src, root).replace('/', '\\')
            py_compile.compile(src, dfile=name, doraise=True, invalidation_mode=mode)
PY
    # What the last run put there goes first (zdos-packages.txt: its
    # entries), then those of this one:
    (cd "$site" && ls -A) >"$BUILD/$arch/zdos-packages.txt"
    for e in $EDITIONS; do
        dest=$ZIGDOS/build/$e/LIBS_3RD/PYTHON/lib/python3.14/site-packages
        mkdir -p "$dest"
        if [ -f "$dest/zdos-packages.txt" ]; then
            while IFS= read -r entry; do
                [ -n "$entry" ] && rm -rf "${dest:?}/$entry"
            done <"$dest/zdos-packages.txt"
        fi
        rsync -a "$site/" "$dest/"
        cp "$BUILD/$arch/zdos-packages.txt" "$dest/"
        echo "Copied to build/$e/LIBS_3RD/PYTHON/lib/python3.14/site-packages"
    done
done
