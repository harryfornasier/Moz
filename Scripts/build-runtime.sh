#!/bin/bash
# Build what Moz needs to run the Linux version of Spotify Soloist on OS X 10.9:
#
#   * Blink, which translates x86-64 Linux programs, with our patch;
#   * our stand-in for libpulse, which plays through Blink;
#   * the few Linux libraries that Soloist uses, taken from Ubuntu.
#
# This is the same as in https://github.com/harryfornasier/psst-mavericks.  Soloist
# itself must not be redistributed, so people get it from Spotify.
set -euo pipefail
. "$(dirname "$0")/common.sh"
cd "$ROOT"
SOURCE=$ROOT/Runtime
OUTPUT=$BUILD/runtime
STAMP=$(cat Scripts/build-runtime.sh Runtime/* | cksum)
[ "$(cat "$OUTPUT.stamp" 2>/dev/null)" != "$STAMP" ] || exit 0
SDKROOT=$(runtime_sdk)
export SDKROOT
CACHE=$BUILD/downloads
mkdir -p "$CACHE/packages"
WORK=$(mktemp -d "$BUILD/runtime.XXXXXX")
trap 'rm -rf "${WORK:?}"' EXIT
mkdir "$WORK/objects" "$WORK/root"
RESULT=$OUTPUT
OUTPUT=$WORK/output

BLINK=5d4016be77e8b9284dbf0e73e46b07d3a0484624
SNAPSHOT=http://snapshot.ubuntu.com/ubuntu/20261229T000000Z/pool/main
PACKAGES="
d8a19cfaa7f524f8027ba84763c984c2ca1667cc73f22c8bf9b9f8160e1019b6 g/glibc/libc6_2.39-0ubuntu8.14_amd64.deb
a03c174318368723a3fe1d0425af58f823e87faf8a34570f098c18314317adf3 g/gcc-14/libatomic1_14.2.0-4ubuntu2~24.04.2_amd64.deb
7f73898296df2842701361260233d9938c7d3b4a8bbdf358db315ad7f156f193 g/gcc-14/libgcc-s1_14.2.0-4ubuntu2~24.04.2_amd64.deb
6feae1120bdccd6ed2c8895b965f83868e6d9bbe02ea95a37c1546ac86608364 c/ca-certificates/ca-certificates_20261130ubuntu0.24.04.1_all.deb
"

# Blink

[ -d "$CACHE/blink.git" ] || git init -q --bare "$CACHE/blink.git"
git -C "$CACHE/blink.git" cat-file -e "$BLINK^{commit}" 2>/dev/null ||
    git -C "$CACHE/blink.git" fetch -q --depth 1 https://github.com/jart/blink "$BLINK"
mkdir "$WORK/blink"
git -C "$CACHE/blink.git" archive "$BLINK" | tar -xf - -C "$WORK/blink"
(cd "$WORK/blink" && patch -s -p1 < "$SOURCE/blink.patch")

# Its configure script would run programs, and find functions that the SDK has
# but 10.9 does not.  This is what 10.9 has.
cp "$WORK/blink/config.h.in" "$WORK/blink/config.h"
for feature in FORK SYNC WAIT4 SYSCTL INT128 SA_LEN MKFIFO WCWIDTH SCHED_H \
    MEMCCPY SEEKDIR REALPATH SETREUID VASPRINTF SETGROUPS MAP_SHARED SIOCGIFCONF \
    DEV_URANDOM SCHED_YIELD GETDOMAINNAME MAP_ANONYMOUS STRUCT_TIMEZONE \
    PTHREAD_PROCESS_SHARED SYS_MOUNT_H PTHREAD_SETCANCELSTATE SOCKATMARK FMA FMAF; do
    sed -i.orig "s|^// #define HAVE_$feature\$|#define HAVE_$feature|" "$WORK/blink/config.h"
done

export TARGET="--target=x86_64-apple-macosx10.9 -isysroot $SDKROOT"
export OBJECTS=$WORK/objects
compile() {
    name=$(basename "$1" .c)
    # The JIT copies the machine code of these.
    case $name in uop | avxjit) extra="-fno-stack-protector -fomit-frame-pointer" ;; *) extra= ;; esac
    clang $TARGET -I. -D_FILE_OFFSET_BITS=64 -D_DARWIN_C_SOURCE -O2 -fno-common \
        -fno-omit-frame-pointer -fno-optimize-sibling-calls -fcf-protection=none \
        -Wno-unguarded-availability -Wno-unguarded-availability-new \
        -Werror=implicit-function-declaration \
        '-DBUILD_TOOLCHAIN="clang"' '-DBUILD_TIMESTAMP=""' '-DBUILD_MODE=""' \
        '-DBLINK_COMMITS=""' '-DBLINK_GITSHA=""' '-DBLINK_UNAME_V="Moz"' '-DCONFIG_ARGUMENTS=""' \
        $extra -c "$1" -o "$OBJECTS/$name.o"
}
export -f compile
(cd "$WORK/blink" && ls blink/*.c | grep -v -e blinkenlights -e oneoff |
    xargs -P 8 -I {} bash -c 'compile {}')
"$AR" rcs "$OBJECTS/blink.a" "$OBJECTS"/*.o
clang $TARGET -mmacosx-version-min=10.9 $LINKER_FLAGS -o "$WORK/blink-mavericks" \
    "$OBJECTS/blink.o" "$OBJECTS/blink.a" -lz -framework AudioUnit -framework CoreAudio
python3 Scripts/check-mavericks.py "$WORK/blink-mavericks" "$SDKROOT"

# Linux libraries

while read -r hash path; do
    [ -n "$hash" ] || continue
    file=$CACHE/packages/$(basename "$path")
    [ -f "$file" ] || curl -fsSL -o "$file" "$SNAPSHOT/$path"
    python3 - "$file" "$hash" <<'PYTHON'
import hashlib, sys
if hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest() != sys.argv[2]:
    sys.exit(f"error: {sys.argv[1]} is not the expected package")
PYTHON
    member=$("$AR" t "$file" | grep '^data\.tar')
    case $member in *.zst) unpack="zstd -d -c" ;; *) unpack="xz -d -c" ;; esac
    "$AR" p "$file" "$member" | $unpack | tar -xf - -C "$WORK/root"
done <<< "$PACKAGES"

LIBRARIES=$OUTPUT/linux/usr/lib/x86_64-linux-gnu
mkdir -p "$LIBRARIES" "$OUTPUT/linux/lib64" "$OUTPUT/linux/etc/ssl/certs" "$OUTPUT/licenses"
FROM=$WORK/root/usr/lib/x86_64-linux-gnu
cp "$FROM/ld-linux-x86-64.so.2" "$OUTPUT/linux/lib64/"
for library in libc.so.6 libm.so.6 libdl.so.2 libpthread.so.0 librt.so.1 libresolv.so.2 \
    libnss_dns.so.2 libnss_files.so.2 libatomic.so.1 libgcc_s.so.1; do
    cp -L "$FROM/$library" "$LIBRARIES/"
done
clang --target=x86_64-linux-gnu -O2 -Wall -fPIC -fvisibility=hidden -ffreestanding \
    -nostdlib -shared -fuse-ld=lld -Wl,-soname,libpulse.so.0 -Wl,--hash-style=both \
    -o "$LIBRARIES/libpulse.so.0" "$SOURCE/libpulse.c"
find "$WORK/root/usr/share/ca-certificates" -name '*.crt' | LC_ALL=C sort |
    while read -r certificate; do cat "$certificate"; done \
    > "$OUTPUT/linux/etc/ssl/certs/ca-certificates.crt"
printf 'passwd: files\ngroup: files\nhosts: files dns\n' > "$OUTPUT/linux/etc/nsswitch.conf"

# Everything else

cp "$WORK/blink-mavericks" "$OUTPUT/blink"
cp Runtime/status.sh "$OUTPUT/"
cp "$WORK/blink/LICENSE" "$OUTPUT/licenses/blink.txt"
cp "$WORK/root/usr/share/doc/libc6/copyright" "$OUTPUT/licenses/glibc.txt"
cp "$WORK/root/usr/share/doc/ca-certificates/copyright" "$OUTPUT/licenses/ca-certificates.txt"
cat > "$OUTPUT/licenses/README.txt" <<TEXT
blink is https://github.com/jart/blink at $BLINK, changed by Runtime/blink.patch
of https://github.com/harryfornasier/Moz, where the source of libpulse.so.0 is, too.

The other libraries in "linux" are unmodified files from Ubuntu 24.04.  The GNU C Library is
under the LGPL 2.1 or later, libatomic and libgcc_s are under the GPL 3 or later with the GCC
Runtime Library Exception.  You can replace any of them.  Packages and their source code:

$(while read -r hash path; do [ -z "$hash" ] || echo "$SNAPSHOT/$(dirname "$path")/"; done <<< "$PACKAGES" | sort -u)
TEXT
rm -rf "$RESULT"
mv "$OUTPUT" "$RESULT"
echo "$STAMP" > "$RESULT.stamp"
echo "Built $RESULT"
