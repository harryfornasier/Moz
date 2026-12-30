#!/bin/bash
# Builds Wine for OS X 10.9, to run the Windows version of Soloist without a translator.
# Runs on a Mac, from the sources of https://github.com/harryfornasier/WFH-Wineskin-personal
# (Wine with what 10.9 lacks), which it takes the compiler and the 10.9 additions from.
# Only 64-bit programs without windows are supported, that is all that Soloist needs.
#
# usage: build-wine.sh SOURCE        SOURCE is a checkout to build in, that nothing else needs
set -euo pipefail
. "$(dirname "$0")/common.sh"
SOURCE=$(cd "$1" && pwd)
SUPPORT=$SOURCE/WineskinSupport
SDK=$(mavericks_sdk)
TOOLS=$SUPPORT/toolchain/build
OUT=$BUILD/wine

export WINESKIN_SYSROOT=$SDK
trap 'tail -n 60 /tmp/wineskin_build.log 2> /dev/null' ERR

# Apple's older linker, as the newer one can't place segments the way Wine needs for 10.9.
mkdir -p "$TOOLS/bin"
printf '#!/bin/sh\nexec "%s" "$@"\n' "$(xcrun -f ld-classic)" > "$TOOLS/bin/ld-classic"
chmod +x "$TOOLS/bin/ld-classic"
# The compiler and tools of the repository, without two that only other parts of it need.
sed -e '/nasm/d' -e '/autoconf/d' -e "s|-fuse-ld=/usr/bin/ld |-fuse-ld=$TOOLS/bin/ld-classic |" \
    "$SUPPORT/toolchain/bootstrap.sh" > "$SUPPORT/toolchain/bootstrap-moz.sh"
bash "$SUPPORT/toolchain/bootstrap-moz.sh"

# shellcheck disable=SC1091
. "$SUPPORT/scripts/env.sh"
FLAGS=$(ws_host_cflags x86_64)

# What 10.9 lacks, for 64-bit programs only.
sed -i '' -e 's/for arch in i386 x86_64/for arch in x86_64/' -e 's|"$OUT/obj/i386.a" ||' \
    -e 's|"$OUT/obj/Metal.i386" ||' "$SUPPORT/polyfill/build-polyfill.sh"
"$SUPPORT/polyfill/build-polyfill.sh"
POLYFILL="-isystem $SUPPORT/polyfill/build/include -isystem $SUPPORT/polyfill/include"

# The packed SDK lacks this file, which Wine's loader needs.
[ -f "$SDK/usr/lib/dylib1.o" ] ||
    "$WS_CLANG" --no-default-config -target x86_64-apple-macosx10.9 -c "$ROOT/Runtime/dylib1.s" -o "$SDK/usr/lib/dylib1.o"

# GnuTLS, which Wine uses for the ciphers of Windows.
PREFIX=$BUILD/wine-libraries
library() {  # NAME VERSION SHA256 URL [ARGUMENTS]
    local name=$1 version=$2 sum=$3 url=$4 work
    shift 4
    [ -f "$PREFIX/$name-$version" ] && return
    download "$(basename "$url")" "$sum" "$url"
    work=$(mktemp -d)
    tar -xf "$BUILD/downloads/$(basename "$url")" -C "$work"
    (cd "$work/$name-$version"
     PKG_CONFIG_LIBDIR=$PREFIX/lib/pkgconfig CC="$WS_HOST_CC $FLAGS" CFLAGS=-O2 CPPFLAGS="-I$PREFIX/include" \
     LDFLAGS="$FLAGS -L$PREFIX/lib" ./configure --prefix="$PREFIX" --host=x86_64-apple-darwin "$@"
     make -j"$JOBS" && make install) > "$BUILD/$name.log" 2>&1 || { tail -n 40 "$BUILD/$name.log"; return 1; }
    rm -rf "$work"
    touch "$PREFIX/$name-$version"
}
mkdir -p "$PREFIX"
library gmp 6.3.0 a3c2b80201b89e68616f4ad30bc66aee4927c3ce50e33929ca819d5c43538898 \
    https://ftp.gnu.org/gnu/gmp/gmp-6.3.0.tar.xz --disable-cxx --disable-shared --enable-static --with-pic
library nettle 3.10.2 fe9ff51cb1f2abb5e65a6b8c10a92da0ab5ab6eaf26e7fc2b675c45f1fb519b5 \
    https://ftp.gnu.org/gnu/nettle/nettle-3.10.2.tar.gz --disable-documentation --disable-openssl \
    --disable-shared --enable-static --with-pic
library gnutls 3.8.13 ffed8ec1bf09c2426d4f14aae377de4753b53e537d685e604e99a8b16ca9c97e \
    https://www.gnupg.org/ftp/gcrypt/gnutls/v3.8/gnutls-3.8.13.tar.xz --enable-shared --disable-static \
    --with-included-libtasn1 --with-included-unistring --without-p11-kit --without-idn --without-tpm \
    --without-tpm2 --without-zlib --without-brotli --without-zstd --without-leancrypto --disable-tools \
    --disable-doc --disable-manpages --disable-tests --disable-nls --disable-cxx --disable-libdane \
    --disable-openssl-compatibility --with-default-trust-store-file=
install_name_tool -id @rpath/libgnutls.30.dylib "$PREFIX/lib/libgnutls.30.dylib"

# Wine.  The answer about -no_huge makes it use its own loader for older systems.
TREE=$SOURCE/build/wine64
mkdir -p "$TREE"
cd "$TREE"
[ -f Makefile ] || PKG_CONFIG_LIBDIR=$PREFIX/lib/pkgconfig ac_cv_cflags__Wl__no_huge=no "$SOURCE/configure" \
    --prefix=/wine --host=x86_64-apple-darwin --enable-win64 --disable-tests --disable-winemac.drv \
    CC="$WS_CCACHE $WS_HOST_CC $FLAGS" OBJC="$WS_CCACHE $WS_HOST_CC $FLAGS" \
    CFLAGS="-O2 $POLYFILL" OBJCFLAGS="-O2 $POLYFILL" \
    LDFLAGS="$FLAGS @$SUPPORT/polyfill/build/link-x86_64.rsp" \
    x86_64_CC="$WS_CCACHE $WS_CLANG" CROSSCFLAGS=-O2 \
    GNUTLS_CFLAGS="-I$PREFIX/include" GNUTLS_LIBS="-L$PREFIX/lib -lgnutls" \
    --with-gnutls --with-coreaudio --without-freetype --without-gstreamer --without-ffmpeg --without-opengl \
    --without-opencl --without-x --without-wayland --without-cups --without-sane --without-gphoto \
    --without-pcap --without-usb --without-v4l2 --without-dbus --without-krb5 --without-netapi --without-oss \
    --without-pulse --without-alsa --without-udev --without-capi --without-inotify --without-vulkan \
    --without-sdl --without-fontconfig
make -j"$JOBS" -O -k > "$BUILD/wine.log" 2>&1 || {
    grep -n -E -B 12 'error:|\*\*\*' "$BUILD/wine.log" | cut -c 1-400 | head -n 150
    exit 1
}
rm -rf "$BUILD/wine-root" "$OUT"
make install-lib DESTDIR="$BUILD/wine-root" > /dev/null
mv "$BUILD/wine-root/wine" "$OUT"
rmdir "$BUILD/wine-root"
cp "$PREFIX/lib/libgnutls.30.dylib" "$OUT/lib/"
cp "$SOURCE/COPYING.LIB" "$OUT/"
python3 "$SUPPORT/scripts/strip-pe.py" "$OUT/lib/wine/x86_64-windows" | tail -n 1
du -sh "$OUT"
