#!/usr/bin/env bash
# libcurl with Mbed TLS and zlib (built first if missing) in sdk-ports.
#   build.sh [x86|x86_64|arm64|riscv64]...   (none: all)
# CURL_SRC: unchanged curl sources; configure runs in build/curl/ARCH.
source "$(dirname "$0")/../../common.sh"
CURL_SRC=${CURL_SRC:-$SRC_ROOT/curl}
[ -f "$CURL_SRC/configure" ] || die "no curl source tree in $CURL_SRC (CURL_SRC=...)"
BUILD=$ZIGDOS/build/curl
PORTS=$ZIGDOS/build/sdk-ports

for arch in $(arches "$@"); do
    select_arch "$arch"
    case $arch in
        x86) host=i686-unknown-linux-musl ;;
        x86_64) host=x86_64-unknown-linux-musl ;;
        arm64) host=aarch64-unknown-linux-musl ;;
        riscv64) host=riscv64-unknown-linux-musl ;;
    esac
    lib=$PORTS/lib/$arch
    [ -f "$lib/libz.a" ] || "$ZIGDOS/ports/libs/zlib/build.sh" "$arch"
    [ -f "$lib/libmbedtls.a" ] || "$ZIGDOS/ports/libs/mbedtls/build.sh" "$arch"
    echo "=== libcurl for $arch ==="
    obj=$BUILD/$arch
    prefix=$obj/install
    # --with-zlib wants a prefix with include/ and lib/:
    zlib=$obj/zlib
    mkdir -p "$zlib/include" "$zlib/lib"
    cp "$PORTS/include/zlib.h" "$PORTS/include/zconf.h" "$zlib/include/"
    cp "$lib/libz.a" "$zlib/lib/"
    (
        cd "$obj"
        export ZDOS_ARCH=$arch
        "$CURL_SRC/configure" --host="$host" --build="$(gcc -dumpmachine)" \
            --prefix="$prefix" --enable-static --disable-shared \
            --with-mbedtls --with-ca-bundle=C:/CONF/CACERT.PEM --without-ca-path \
            --disable-ftp --disable-file --disable-ldap --disable-ldaps --disable-rtsp \
            --disable-dict --disable-telnet --disable-tftp --disable-pop3 --disable-imap \
            --disable-smb --disable-smtp --disable-gopher --disable-mqtt --disable-ipv6 \
            --disable-threaded-resolver --disable-unix-sockets \
            --with-zlib="$zlib" --without-brotli --without-zstd --without-libpsl \
            --without-libidn2 --without-nghttp2 --without-nghttp3 --without-quiche \
            --without-ngtcp2 --without-libssh2 --without-librtmp \
            --disable-manual --disable-docs \
            CC="$SDK/bin/zdos-cc" AR="$SDK/bin/zdos-ar" RANLIB="$SDK/bin/zdos-ranlib"
        grep -q '^#define USE_MBEDTLS 1' lib/curl_config.h || { echo "configured without Mbed TLS"; exit 1; }
        make -j"$(cpus)" -C lib
        make -C lib install
        make -C include install
    ) >"$obj.log" 2>&1 || die "curl failed for $arch: build/curl/$arch.log"
    mkdir -p "$lib" "$PORTS/include/curl"
    cp "$prefix/lib/libcurl.a" "$lib/"
    cp "$prefix"/include/curl/*.h "$PORTS/include/curl/"
    echo "Copied to build/sdk-ports/lib/$arch/libcurl.a"
done
