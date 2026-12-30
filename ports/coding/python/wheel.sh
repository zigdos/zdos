#!/usr/bin/env bash
# Wheels for ZDOS from sources: modules as .zdl libraries.
#   wheel.sh [--arch=CPU] [--out=DIR] [--pip=ARGS] SOURCE...
# SOURCE: a folder, an sdist (.tar.gz, .zip), or a name (psycopg-c==3.2.9).
# Built by a Python of the same version for the build machine
# (build/python/host) with zdos-cc and the ZDOS Python configuration,
# tagged cp314-cp314-zdos_x86_64, into DIR (build/python/wheels/CPU).
# Build requirements: their own environment in build/python/wheel-envs.
# WHEEL_CFLAGS, WHEEL_LDFLAGS: more flags for the package;
# WHEEL_BUILD_ARGS: for its build (-C key=value).
# Needs build.sh for that CPU.
source "$(dirname "$0")/../../common.sh"
PORT=$ZIGDOS/ports/coding/python
BUILD=$ZIGDOS/build/python
arch=x86_64
out=
pip_args=()
while [ $# -gt 0 ]; do
    case $1 in
        --arch=*) arch=${1#--arch=} ;;
        --out=*) out=${1#--out=} ;;
        --pip=*) read -ra pip_args <<<"${1#--pip=}" ;;
        *) break ;;
    esac
    shift
done
[ $# -gt 0 ] || die "usage: wheel.sh [--arch=CPU] [--out=DIR] SOURCE..."
select_arch "$arch"
obj=$BUILD/$arch
[ -f "$obj/pybuilddir.txt" ] || die "no Python for $arch: ports/coding/python/build.sh $arch"
VERSION=$(sed -n 's/^#define PY_VERSION *"\([0-9.]*\)".*/\1/p' "$BUILD/src/Include/patchlevel.h")
SHORT=${VERSION%.*}
HOST=$BUILD/host/bin/python$SHORT
out=${out:-$BUILD/wheels/$arch}
mkdir -p "$out"
out=$(cd "$out" && pwd)

# BUILD ENVIRONMENT

# The build machine Python with pip (downloads, reading pyproject.toml);
# each package builds in an environment of its build requirements
# (build/python/wheel-envs, one per set, kept):
ENV=$BUILD/wheel-env
if [ ! -x "$ENV/bin/python" ]; then
    "$HOST" -m venv "$ENV" || die "no venv in $ENV"
    "$ENV/bin/python" -m pip install -q --upgrade pip || die "pip failed in $ENV"
fi
PY=$ENV/bin/python
build_env() { # REQUIREMENT...: the environment's folder
    local key dir mesonpy
    key=$(printf '%s\n' build wheel setuptools "$@" | sort -u | sha1sum | cut -c1-12)
    dir=$BUILD/wheel-envs/$key
    if [ ! -x "$dir/bin/python" ]; then
        "$HOST" -m venv "$dir" >&2 || die "no venv in $dir"
        "$dir/bin/python" -m pip install -q --upgrade pip build wheel setuptools ninja patchelf "$@" \
            ${pip_args[@]+"${pip_args[@]}"} >&2 || { rm -rf "$dir"; die "can't install $*"; }
        # meson-python takes modules by their suffix: .zdl too:
        mesonpy=$("$dir/bin/python" -c 'import importlib.util as u; s = u.find_spec("mesonpy"); print(s.origin if s else "")')
        if [ -n "$mesonpy" ]; then
            sed -i 's/(?:so|pyd|dll)\$/(?:so|pyd|dll|zdl)$/' "$mesonpy"
            grep -q 'so|pyd|dll|zdl' "$mesonpy" || die "can't teach $mesonpy the .zdl suffix"
        fi
    fi
    echo "$dir"
}

# The ZDOS Python configuration (its _sysconfigdata), the CPU
# headers and stubs (build.sh installs them in build/sdk-ports):
data=$obj/$(cat "$obj/pybuilddir.txt")
name=$(cd "$data" && ls _sysconfigdata_*.py | sed -n 1p)
[ -n "$name" ] || die "no _sysconfigdata in $data"
inc=$ZIGDOS/build/sdk-ports/include/$arch/python$SHORT
[ -f "$inc/zdos_pydata.h" ] || die "no Python headers in $inc: ports/coding/python/build.sh $arch"
case $arch in
    x86) machine=i686 ;;
    arm64) machine=aarch64 ;;
    *) machine=$arch ;;
esac
# numpy headers of this CPU (its sizes: long has 4 bytes on x86), from
# its wheel, for modules built on numpy; else the build machine ones:
npinc=
npwhl=$(ls "$out"/numpy-*.whl 2>/dev/null | sed -n 1p || true)
if [ -n "$npwhl" ]; then
    npinc=$BUILD/numpy-include/$arch
    if [ ! -d "$npinc" ] || [ "$npwhl" -nt "$npinc" ]; then
        rm -rf "$npinc"
        mkdir -p "$npinc"
        (cd "$npinc" && unzip -q "$npwhl" 'numpy/_core/include/*') || die "no headers in $npwhl"
    fi
    npinc=$npinc/numpy/_core/include
fi
cross=(env _PYTHON_HOST_PLATFORM="zdos-$machine" _PYTHON_SYSCONFIGDATA_NAME="${name%.py}"
    _PYTHON_SYSCONFIGDATA_PATH="$data" ZDOS_ARCH="$arch" CFLAGS="-O2 -DNDEBUG -I$inc ${WHEEL_CFLAGS:-}"
    CXXFLAGS="-O2 -DNDEBUG -I$inc ${WHEEL_CFLAGS:-}" LDFLAGS="-L$ZIGDOS/build/sdk-ports/lib/$arch ${WHEEL_LDFLAGS:-}"
    PKG_CONFIG_LIBDIR="$ZIGDOS/build/sdk-ports/lib/$arch/pkgconfig" PKG_CONFIG_PATH= PYTHONPATH="$BUILD/wheel-site"
    ZDOS_PYTHON_INCLUDE="$inc" ZDOS_NUMPY_INCLUDE="$npinc")
# setuptools names stable-ABI modules from the importlib suffixes, those
# of the build machine (.abi3.so): the ZDOS ones in their place
mkdir -p "$BUILD/wheel-site"
# sysconfig gives the ZDOS headers (for Meson), not the build machine ones:
cat >"$BUILD/wheel-site/sitecustomize.py" <<'PY'
import os
if os.environ.get('_PYTHON_HOST_PLATFORM', '').startswith('zdos-'):
    import importlib.machinery, sysconfig
    importlib.machinery.EXTENSION_SUFFIXES[:] = [sysconfig.get_config_var('EXT_SUFFIX'), '.abi3.zdl', '.zdl']
    inc = os.environ['ZDOS_PYTHON_INCLUDE']
    get_path, get_paths, get_config_var = sysconfig.get_path, sysconfig.get_paths, sysconfig.get_config_var
    def path(name, *a, **k):
        return inc if name in ('include', 'platinclude') else get_path(name, *a, **k)
    def paths(*a, **k):
        return dict(get_paths(*a, **k), include=inc, platinclude=inc)
    def config_var(name):
        return inc if name in ('INCLUDEPY', 'CONFINCLUDEPY') else get_config_var(name)
    sysconfig.get_path, sysconfig.get_paths, sysconfig.get_config_var = path, paths, config_var
    # numpy.get_include(): the ZDOS numpy headers, once numpy loads:
    npinc = os.environ.get('ZDOS_NUMPY_INCLUDE')
    if npinc:
        import importlib.abc, importlib.util, sys
        class NumpyHeaders(importlib.abc.MetaPathFinder):
            def find_spec(self, name, path, target=None):
                if name != 'numpy':
                    return None
                sys.meta_path.remove(self)
                spec = importlib.util.find_spec(name)
                if spec is not None and spec.loader is not None:
                    run = spec.loader.exec_module
                    def exec_module(module):
                        run(module)
                        get = lambda: npinc
                        module.get_include = get
                        sys.modules['numpy.lib._utils_impl'].get_include = get
                    spec.loader.exec_module = exec_module
                return spec
        sys.meta_path.insert(0, NumpyHeaders())
PY

# The Meson cross file (meson-python: numpy ...): the compilers, the
# flags above, the link of a module (zdos-cc -shared from Meson itself);
# long double as zig cc makes it:
case $arch in
    x86) cpu_family=x86 ld_format=INTEL_EXTENDED_12_BYTES_LE ;;
    x86_64) cpu_family=x86_64 ld_format=INTEL_EXTENDED_16_BYTES_LE ;;
    arm64) cpu_family=aarch64 ld_format=IEEE_QUAD_LE ;;
    riscv64) cpu_family=riscv64 ld_format=IEEE_QUAD_LE ;;
esac
meson_cross() { # ENV: its cross file
    cat >"$1/meson-$arch.ini" <<INI
[binaries]
c = ['$SDK/bin/zdos-cc', '--arch=$arch']
cpp = ['$SDK/bin/zdos-c++', '--arch=$arch']
ar = '$SDK/bin/zdos-ar'
strip = 'true'
pkg-config = 'pkg-config'
cython = '$1/bin/cython'

[built-in options]
c_args = ['-O2', '-g0', '-DNDEBUG', '-I$inc', '--zdl']
cpp_args = ['-O2', '-g0', '-DNDEBUG', '-I$inc', '--zdl']
c_link_args = ['--export-pyinit', '-L$ZIGDOS/build/sdk-ports/lib/$arch', '-lpython$SHORT']
cpp_link_args = ['--export-pyinit', '-L$ZIGDOS/build/sdk-ports/lib/$arch', '-lpython$SHORT']

[properties]
needs_exe_wrapper = true
longdouble_format = '$ld_format'

[host_machine]
system = 'zdos'
cpu_family = '$cpu_family'
cpu = '$cpu_family'
endian = 'little'
INI
    echo "$1/meson-$arch.ini"
}

# A maturin project (PyO3, Rust): zdos-cargo --zdl builds its cdylib as
# a library with the Python stubs and data cells; the wheel is put
# together here from [tool.maturin] (python-source, module-name) and
# PKG-INFO
rust_wheel() {
    local tree=$1 lib=$ZIGDOS/build/sdk-ports/lib/$arch width=64 triple
    [ "$arch" = x86 ] && width=32
    case $arch in
        x86) triple=i586-unknown-linux-musl ;;
        x86_64) triple=x86_64-unknown-linux-musl ;;
        arm64) triple=aarch64-unknown-linux-musl ;;
        riscv64) triple=riscv64gc-unknown-linux-musl ;;
    esac
    printf 'implementation=CPython\nversion=%s\nshared=true\nabi3=false\nlib_name=python%s\nlib_dir=%s\npointer_width=%s\nbuild_flags=\nsuppress_build_script_link_lines=true\n' \
        "$SHORT" "$SHORT" "$lib" "$width" >"$work.pyo3"
    # the pyo3 extension-module feature, where it takes pyo3 (orjson
    # takes pyo3-ffi alone):
    # (its crates from crates.io, not a vendored copy: the rebuilt std
    # needs crates the copy lacks; Cargo.lock keeps the versions):
    local c
    for c in "$tree/.cargo/config.toml" "$tree/.cargo/config"; do
        if [ -f "$c" ] && grep -q 'replace-with' "$c"; then mv "$c" "$c.vendored"; fi
    done
    # Short file names:
    local T=${triple//-/_} remap
    remap="--remap-path-prefix=${CARGO_HOME:-$HOME/.cargo}=cargo --remap-path-prefix=${RUSTUP_HOME:-$HOME/.rustup}=rustup"
    export "CARGO_TARGET_${T^^}_RUSTFLAGS=$remap --remap-path-prefix=$ZIGDOS=zdos"
    local features=()
    grep -q '^pyo3 *=' "$tree/Cargo.toml" && features=(--features pyo3/extension-module)
    (cd "$tree" && PATH="$HOME/.cargo/bin:$PATH" PYO3_CONFIG_FILE="$work.pyo3" \
        ZDOS_CARGO_LIBS="-L$lib -lpython$SHORT-cells -lpython$SHORT" \
        "$SDK/bin/zdos-cargo" --arch="$arch" --zdl build --release --lib ${features[@]+"${features[@]}"}) \
        >"$work.log" 2>&1 || { tail -30 "$work.log"; die "$(basename "$tree") failed: build/python/wheel-work.log"; }
    "$PY" - "$tree" "$triple" "$machine" "$SHORT" "$out" <<'PY'
import base64, glob, hashlib, os, re, sys, tomllib, zipfile
tree, triple, machine, short, out = sys.argv[1:]
cfg = tomllib.load(open(os.path.join(tree, 'pyproject.toml'), 'rb'))
mat = cfg.get('tool', {}).get('maturin', {})
info = open(os.path.join(tree, 'PKG-INFO')).read()
name = re.search(r'^Name: *(.+)$', info, re.M).group(1).strip()
version = re.search(r'^Version: *(.+)$', info, re.M).group(1).strip()
module = mat.get('module-name', name.replace('-', '_'))
src = os.path.join(tree, mat.get('python-source', '.'))
v = short.replace('.', '')
dist = re.sub(r'[-_.]+', '_', name).lower()
files = {}
top = os.path.join(src, module.split('.')[0])
# a package of the same name (the maturin mixed layout): the module in it
place = module.replace('.', '/')
if '.' not in module and os.path.isdir(top):
    place = f'{module}/{module}'
if os.path.isdir(top):
    for d, dirs, fs in os.walk(top):
        dirs[:] = [x for x in dirs if x != '__pycache__']
        for f in fs:
            path = os.path.join(d, f)
            files[os.path.relpath(path, src).replace(os.sep, '/')] = open(path, 'rb').read()
lib = [f for f in glob.glob(os.path.join(tree, 'target', triple, 'release', '*.so'))][0]
files[place + f'.cpython-{v}-{machine}-zdos.zdl'] = open(lib, 'rb').read()
di = f'{dist}-{version}.dist-info'
files[f'{di}/METADATA'] = info.encode()
for lic in re.findall(r'^License-File: *(.+)$', info, re.M):
    path = os.path.join(tree, lic.strip())
    if os.path.isfile(path):
        files[f'{di}/licenses/{lic.strip()}'] = open(path, 'rb').read()
files[f'{di}/WHEEL'] = (f'Wheel-Version: 1.0\nGenerator: zdos wheel.sh\nRoot-Is-Purelib: false\n'
                        f'Tag: cp{v}-cp{v}-zdos_{machine}\n').encode()
record = []
for n, data in files.items():
    h = base64.urlsafe_b64encode(hashlib.sha256(data).digest()).rstrip(b'=').decode()
    record.append(f'{n},sha256={h},{len(data)}')
record.append(f'{di}/RECORD,,')
files[f'{di}/RECORD'] = ('\n'.join(record) + '\n').encode()
whl = os.path.join(out, f'{dist}-{version}-cp{v}-cp{v}-zdos_{machine}.whl')
with zipfile.ZipFile(whl, 'w', zipfile.ZIP_DEFLATED) as z:
    for n, data in files.items():
        z.writestr(n, data)
print(whl)
PY
}

# WHEELS

work=$BUILD/wheel-work
for src in "$@"; do
    rm -rf "$work"
    mkdir -p "$work/dl"
    if [ -d "$src" ]; then
        tree=$(cd "$src" && pwd)
    else
        if [ -f "$src" ]; then
            archive=$(cd "$(dirname "$src")" && pwd)/$(basename "$src")
        else
            "$PY" -m pip download -q --no-deps --no-binary :all: -d "$work/dl" "$src" || die "can't download $src"
            archive=$(ls "$work"/dl/* | sed -n 1p)
        fi
        mkdir -p "$work/src"
        case $archive in
            *.zip) (cd "$work/src" && unzip -q "$archive") ;;
            *) tar -xf "$archive" -C "$work/src" ;;
        esac
        tree=$(ls -d "$work"/src/* | sed -n 1p)
    fi
    echo "=== $(basename "$tree") for $arch ==="
    # package data of *.so files (aio-libs' setup.cfg): *.zdl ones too:
    if [ -f "$tree/setup.cfg" ] && grep -q '^[[:space:]]*\*\.so[[:space:]]*$' "$tree/setup.cfg" &&
        ! grep -q '\*\.zdl' "$tree/setup.cfg"; then
        sed -i 's/^\([[:space:]]*\)\*\.so[[:space:]]*$/&\n\1*.zdl/' "$tree/setup.cfg"
    fi
    if [ "$("$PY" -c 'import sys, tomllib; print(tomllib.load(open(sys.argv[1], "rb")).get("build-system", {}).get("build-backend", ""))' "$tree/pyproject.toml" 2>/dev/null)" = maturin ]; then
        rust_wheel "$tree"
        continue
    fi
    # its build requirements, in the build machine Python:
    reqs=$("$PY" - "$tree" <<'PY'
import sys, tomllib, os
p = os.path.join(sys.argv[1], 'pyproject.toml')
if os.path.exists(p):
    print('\n'.join(tomllib.load(open(p, 'rb')).get('build-system', {}).get('requires', [])))
PY
)
    req_list=()
    [ -n "$reqs" ] && mapfile -t req_list <<<"$reqs"
    benv=$(build_env ${req_list[@]+"${req_list[@]}"})
    # and what its backend asks for besides (Cython for yarl, ninja for
    # meson-python ...), as isolated pip builds install:
    (cd "$tree" && "${cross[@]}" "$benv/bin/python" -c 'import build, pyproject_hooks, sys
r = build.ProjectBuilder(".", runner=pyproject_hooks.quiet_subprocess_runner).get_requires_for_build("wheel")
open(sys.argv[1], "w").write("\n".join(r))' "$work.reqs") || die "$(basename "$tree"): no requirements"
    dyn=$(cat "$work.reqs")
    if [ -n "$dyn" ]; then
        mapfile -t dyn_list <<<"$dyn"
        "$benv/bin/python" -m pip install -q "${dyn_list[@]}" ${pip_args[@]+"${pip_args[@]}"} ||
            die "can't install $dyn"
    fi
    backend=$("$PY" -c 'import sys, tomllib; print(tomllib.load(open(sys.argv[1], "rb")).get("build-system", {}).get("build-backend", ""))' "$tree/pyproject.toml" 2>/dev/null || true)
    meson=
    [ "$backend" = mesonpy ] && meson="-Csetup-args=--cross-file=$(meson_cross "$benv")"
    # shellcheck disable=SC2086 # WHEEL_BUILD_ARGS: words
    (cd "$tree" && "${cross[@]}" PATH="$benv/bin:$PATH" "$benv/bin/python" -m build --wheel --no-isolation $meson ${WHEEL_BUILD_ARGS:-} --outdir "$out" .) \
        >"$work.log" 2>&1 ||
        { tail -40 "$work.log"; die "$(basename "$tree") failed: build/python/wheel-work.log"; }
    ls -t "$out"/*.whl | sed -n 1p
done
