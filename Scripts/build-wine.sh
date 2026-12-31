#!/bin/bash
# Builds Wine for OS X 10.9, to try the Windows version of Soloist in it.  Runs on a Mac.
# Everything comes from https://github.com/harryfornasier/WFH-Wineskin-personal, with its own
# scripts and settings: the driver for windows, FreeType, OpenGL, GStreamer and FFmpeg included.
# Only the 32-bit half is missing, as Soloist does not need it, and newer Macs can't run it.
#
# usage: build-wine.sh SOURCE        SOURCE is a checkout to build in, that nothing else needs
set -euo pipefail
. "$(dirname "$0")/common.sh"
SOURCE=$(cd "$1" && pwd)
SUPPORT=$SOURCE/WineskinSupport
SDK=$(mavericks_sdk)
TOOLS=$SUPPORT/toolchain/build
OUT=$BUILD/wine
LOG=/tmp/wineskin_build.log
export WINESKIN_SYSROOT=$SDK
: > $LOG
report() {
    [ "$1" -eq 0 ] && return
    grep -n -E -A 6 ' error: |ld: |ERROR:|Undefined symbols|\*\*\*' $LOG | cut -c 1-260 | head -n 200
    echo ...
    tail -n 15 $LOG | cut -c 1-260
}
trap 'report $?' EXIT

# change FILE [SED ARGUMENTS]: changes one of the scripts, and stops if that did nothing.
change() {
    local file=$SUPPORT/$1
    shift
    cp "$file" "$file.before"
    sed -i '' "$@" "$file"
    if cmp -s "$file" "$file.before"; then echo "error: nothing to change in $file" >&2; return 1; fi
}
if [ ! -f "$SOURCE/changed-for-moz" ]; then
    # Apple's older linker, as the newer one can't place segments the way Wine needs for 10.9.
    change toolchain/bootstrap.sh -e '/autoconf/d' -e "s|-fuse-ld=/usr/bin/ld |-fuse-ld=$TOOLS/bin/ld-classic |"
    change polyfill/build-polyfill.sh -e 's/for arch in i386 x86_64/for arch in x86_64/' -e 's|"$OUT/obj/i386.a" ||' \
        -e 's|"$OUT/obj/Metal.i386" ||'
    change deps/build_deps.sh -e 's/for arch in i386 x86_64/for arch in x86_64/' -e 's|"$WORK/i386/prefix/lib/[^"]*" ||' \
        -e '/^fetch .*wine-mono/d' -e '/^echo .*wine-mono/d'
    change deps/build_media.sh -e 's/for arch in i386 x86_64/for arch in x86_64/' -e 's/for a in i386 x86_64/for a in x86_64/' \
        -e 's|"$TMP/i386" ||' -e 's|^P32="$MW/i386/prefix"|P32="$MW/x86_64/prefix"|' \
        -e "s|/usr/local/bin/python3|$(command -v python3)|" -e 's/"meson==1.5.2" ninja/"meson==1.5.2" ninja packaging setuptools/' \
        -e 's/^    export CFLAGS="-O2" /    export OBJCXX="$CXX" CFLAGS="-O2" /'
    # The debug information would get removed again.
    change scripts/configure-wine.sh -e 's/-O2 -g/-O2/g'
    # The packed SDK lacks this constant, from IOGraphicsTypes.h of later ones.
    change ../dlls/winemac.drv/cocoa_display.m -e 's/ kDisplayModeNativeFlag / 0x02000000 /'
    touch "$SOURCE/changed-for-moz"
fi

mkdir -p "$TOOLS/bin"
printf '#!/bin/sh\nexec "%s" "$@"\n' "$(xcrun -f ld-classic)" > "$TOOLS/bin/ld-classic"
chmod +x "$TOOLS/bin/ld-classic"
# The packed SDK lacks this file, which Wine's loader needs.
[ -f "$SDK/usr/lib/dylib1.o" ] || clang -target x86_64-apple-macosx10.9 -c "$ROOT/Runtime/dylib1.s" -o "$SDK/usr/lib/dylib1.o"

step() { echo "== $* ($(date +%T))"; "$@"; }
step bash "$SUPPORT/toolchain/bootstrap.sh"
step bash "$SUPPORT/deps/build_deps.sh"
# This answer makes Wine use its own loader for older systems.
export ac_cv_cflags__Wl__no_huge=no
# Shows all problems at once.
export MAKEFLAGS=-k
step bash "$SUPPORT/build.sh" 64
unset MAKEFLAGS

# shellcheck disable=SC1091
. "$SUPPORT/scripts/env.sh"
TREE=$SOURCE/build/wine64
rm -rf "$BUILD/wine-root" "$OUT"
make -C "$TREE" -j"$JOBS" install-lib DESTDIR="$BUILD/wine-root" > /dev/null
mv "$BUILD/wine-root$WS_APP_ROOT/Contents/Resources/Engine" "$OUT"
# As its stage-engine.sh does it.
cp "$WS_DEPS/lib/libfreetype.6.dylib" "$WS_DEPS/lib/libgnutls.30.dylib" "$OUT/lib/"
while read -r lib; do cp -L "$WS_DEPS/lib/$lib" "$OUT/lib/$lib"; done < "$WS_DEPS/lib/media-runtime.txt"
cp -R "$WS_DEPS/lib/gstreamer-1.0" "$OUT/lib/"
mkdir -p "$OUT/libexec/gstreamer-1.0"
cp "$WS_DEPS/libexec/gstreamer-1.0/gst-plugin-scanner" "$OUT/libexec/gstreamer-1.0/"
cp "$SOURCE/COPYING.LIB" "$OUT/"
python3 "$SUPPORT/scripts/strip-pe.py" "$OUT/lib/wine/x86_64-windows" | tail -n 1

# A small program for the test, that asks Windows for its AAC decoder.
cd "$TREE"
"$WS_CLANG" -c -o "$BUILD/decoder.o" "$ROOT/Tests/decoder.c" -Iinclude -I"$SOURCE/include" -I"$SOURCE/include/msvcrt" \
    -D_MSVCR_VER=0 -D__WINE_PE_BUILD -DUNICODE -target x86_64-windows --no-default-config -fno-builtin -Os
tools/winegcc/winegcc -o "$BUILD/decoder.exe" --winebuild tools/winebuild/winebuild --wine-objdir . --cc-cmd="$WS_CLANG" \
    -b x86_64-windows -mconsole -nostartfiles -nodefaultlibs -Wl,--entry,entry "$BUILD/decoder.o" \
    dlls/ole32/x86_64-windows/libole32.a dlls/kernel32/x86_64-windows/libkernel32.a --no-default-config
du -sh "$OUT"
