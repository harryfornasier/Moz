#!/bin/bash
# Build Mbed TLS, zlib and libcurl as static libraries in build/libraries.
#
# The TLS of OS X 10.9 and its root certificates are too old for the servers of Spotify.
# Its zlib is too old for curl.
set -euo pipefail
. "$(dirname "$0")/common.sh"
OUTPUT=$BUILD/libraries
MBEDTLS=3.6.7
ZLIB=1.3.2
CURL=8.24.0
STAMP="mbedtls $MBEDTLS, zlib $ZLIB, curl $CURL, 1"
[ "$(cat "$OUTPUT/stamp" 2>/dev/null)" != "$STAMP" ] || exit 0

SDK=$(mavericks_sdk)
download mbedtls-$MBEDTLS.tar.bz2 a7e8bcbec0e6f761b4af24f25677626b35f762f68eef79c08677a363212d11f6 \
    https://github.com/Mbed-TLS/mbedtls/releases/download/mbedtls-$MBEDTLS/mbedtls-$MBEDTLS.tar.bz2
download zlib-$ZLIB.tar.gz bb329a0a2cd0274d05519d61c667c062e06990d72e125ee2dfa8de64f0119d16 \
    https://github.com/madler/zlib/releases/download/v$ZLIB/zlib-$ZLIB.tar.gz
download curl-$CURL.tar.xz fc2186817a3966cc99567da5d7284bcd5ed0538d654a634f666ebeeeebe4b174 \
    https://curl.se/download/curl-$CURL.tar.xz
# https://curl.se/docs/caextract.html
download cacert-2026-12-03.pem e356a5219f234da64b8589947e3a6f1ed9fc0906358c8d354d804bf3c0ff2f12 \
    https://curl.se/ca/cacert-2026-12-03.pem

WORK=$(mktemp -d "$BUILD/libraries.XXXXXX")
trap 'rm -rf "${WORK:?}"' EXIT
tar -xf "$BUILD/downloads/mbedtls-$MBEDTLS.tar.bz2" -C "$WORK"
tar -xf "$BUILD/downloads/zlib-$ZLIB.tar.gz" -C "$WORK"
tar -xf "$BUILD/downloads/curl-$CURL.tar.xz" -C "$WORK"
mkdir -p "$WORK/out/lib"
FLAGS="--target=$TARGET -isysroot $SDK -O2 -Wno-unused-command-line-argument"

# There is no clock_gettime() on 10.9.
cat > "$WORK/moz_config.h" <<'HEADER'
#define MBEDTLS_PLATFORM_MS_TIME_ALT
HEADER
cat > "$WORK/moz_time.c" <<'SOURCE'
#include <mach/mach_time.h>
#include "mbedtls/platform_time.h"
mbedtls_ms_time_t mbedtls_ms_time(void)
{
    static mach_timebase_info_data_t base;
    if (base.denom == 0) mach_timebase_info(&base);
    return (mbedtls_ms_time_t) ((double) mach_absolute_time() * base.numer / base.denom / 1e6);
}
SOURCE
(
    cd "$WORK/mbedtls-$MBEDTLS"
    mkdir objects
    ls library/*.c 3rdparty/everest/library/{everest,x25519,Hacl_Curve25519_joined}.c "$WORK/moz_time.c" |
        FLAGS="$FLAGS" CC="$CC" WORK="$WORK" xargs -P "$JOBS" -I {} bash -c '
            $CC $FLAGS -Iinclude -Ilibrary -I3rdparty/everest/include \
                -I3rdparty/everest/include/everest -I3rdparty/everest/include/everest/kremlib \
                "-DMBEDTLS_USER_CONFIG_FILE=\"$WORK/moz_config.h\"" \
                -c "$1" -o "objects/$(basename "$1" .c).o"' _ {}
    # curl looks for these three.
    "$AR" rcs "$WORK/out/lib/libmbedtls.a" objects/*.o
    "$RANLIB" "$WORK/out/lib/libmbedtls.a"
    "$AR" rcs "$WORK/out/lib/libmbedx509.a" objects/version.o
    "$AR" rcs "$WORK/out/lib/libmbedcrypto.a" objects/version.o
    cp -R include "$WORK/out/include"
)
(
    cd "$WORK/zlib-$ZLIB"
    # shellcheck disable=SC2086
    $CC $FLAGS -DHAVE_UNISTD_H -c ./*.c
    "$AR" rcs "$WORK/out/lib/libz.a" ./*.o
    "$RANLIB" "$WORK/out/lib/libz.a"
    cp zlib.h zconf.h "$WORK/out/include/"
)
(
    cd "$WORK/curl-$CURL"
    # Only HTTP and WebSocket.  Whatever is missing on 10.9 fails to link in the checks.
    if ! ./configure -q --host=x86_64-apple-darwin13 --prefix="$WORK/out" \
        CC="$CC $FLAGS $LINKER_FLAGS" AR="$AR" RANLIB="$RANLIB" \
        --disable-shared --enable-static --with-mbedtls="$WORK/out" --without-ca-bundle \
        --without-ca-path --without-libpsl --without-brotli --without-zstd --without-nghttp2 \
        --without-libidn2 --without-apple-idn --with-zlib="$WORK/out" \
        --disable-ftp --disable-file --disable-ldap --disable-rtsp --disable-dict \
        --disable-telnet --disable-tftp --disable-pop3 --disable-imap --disable-smb \
        --disable-smtp --disable-gopher --disable-mqtt --disable-manual --disable-docs \
        --disable-ntlm --disable-kerberos-auth --disable-negotiate-auth --disable-aws \
        --disable-dependency-tracking --enable-websockets --enable-threaded-resolver \
        > "$WORK/configure.log" 2>&1
    then
        tail -n 30 "$WORK/configure.log" config.log >&2
        exit 1
    fi
    make -s -j "$JOBS" -C lib > "$WORK/make.log" 2>&1 || { tail -n 40 "$WORK/make.log" >&2; exit 1; }
    make -s -C lib install-libLTLIBRARIES > /dev/null
    make -s -C include install > /dev/null
)
cp "$BUILD/downloads/cacert-2026-12-03.pem" "$WORK/out/cacert.pem"
mkdir "$WORK/out/licenses"
cp "$WORK/curl-$CURL/COPYING" "$WORK/out/licenses/curl.txt"
cp "$WORK/mbedtls-$MBEDTLS/LICENSE" "$WORK/out/licenses/mbedtls.txt"
cp "$WORK/zlib-$ZLIB/LICENSE" "$WORK/out/licenses/zlib.txt"
echo "$STAMP" > "$WORK/out/stamp"
rm -rf "$OUTPUT"
mv "$WORK/out" "$OUTPUT"
echo "Built $OUTPUT"
