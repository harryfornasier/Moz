#!/bin/bash
# Builds build/Moz.app and an archive of it, on a Mac or on Linux.
# On Linux this needs clang, lld, llvm, make, python3, curl and xz,
# and build/moz-linux.iso from Machine/build.sh.
#
#   --tests    also build build/tests, which has the programs for Tests/run.sh
set -euo pipefail
# shellcheck source=common.sh
source "$(dirname "$0")/common.sh"
VERSION=${MOZ_VERSION:-1.5.1}

"$ROOT/Scripts/build-libraries.sh"
if [ ! -f "$BUILD/moz-linux.iso" ]; then
    echo "error: build/moz-linux.iso is missing, which Machine/build.sh makes on Linux" >&2
    exit 1
fi

SDK=$(mavericks_sdk)
OBJECTS=$BUILD/objects
FLAGS="--target=$TARGET -isysroot $SDK -Os -g0 -fvisibility=hidden -fstack-protector -Wall -Wextra -Wno-unused-parameter -Werror"
INCLUDES="-I$BUILD/libraries/include -I$ROOT/Source/Core -I$ROOT/Source/Player -I$ROOT/Source/UI"

# compile SOURCE...: puts the objects into $OBJECTS.
compile() {
    mkdir -p "$OBJECTS"
    export CC FLAGS INCLUDES OBJECTS
    # shellcheck disable=SC2016
    printf '%s\0' "$@" | xargs -0 -n 1 -P "$JOBS" bash -c '
        $CC $FLAGS -fobjc-arc $INCLUDES -c "$1" -o "$OBJECTS/$(basename "$1" .m).o"' _
}

# link OUTPUT OBJECT...
link() {
    local output=$1
    shift
    # shellcheck disable=SC2086
    $CC --target="$TARGET" -isysroot "$SDK" $LINKER_FLAGS -Wl,-dead_strip -o "$output" "$@" \
        "$BUILD"/libraries/lib/lib{curl,mbedtls,z}.a -framework Cocoa -framework QuartzCore -framework Accelerate \
        -framework IOKit -framework SystemConfiguration -framework Security
}

rm -rf "$OBJECTS"
compile "$ROOT"/Source/*/*.m
APP=$BUILD/Moz.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Machine"
link "$APP/Contents/MacOS/Moz" "$OBJECTS"/*.o
STRIP=$(command -v llvm-strip || command -v strip)
"$STRIP" -x "$APP/Contents/MacOS/Moz"
sed "s/@VERSION@/$VERSION/" "$ROOT/Resources/Info.plist" > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
cp "$ROOT/Resources/Moz.icns" "$APP/Contents/Resources/"
cp "$BUILD/libraries/cacert.pem" "$APP/Contents/Resources/"
cp "$BUILD/moz-linux.iso" "$ROOT"/Machine/{machine,install,status}.sh "$APP/Contents/Resources/Machine/"
# The last one for 10.9.  Machine/VirtualBox.txt tells what has to come with it.
download VirtualBox-5.1.38-122592-OSX.dmg ab97de5855e4aa2804f4a6219d0e4f5b14795f40c9c07b3a61bf81cf2cef5ed9 \
    https://download.virtualbox.org/virtualbox/5.1.38/VirtualBox-5.1.38-122592-OSX.dmg
cp "$BUILD/downloads/VirtualBox-5.1.38-122592-OSX.dmg" "$APP/Contents/Resources/Machine/VirtualBox.dmg"
mkdir "$APP/Contents/Resources/Licenses"
cp "$ROOT/LICENSE" "$APP/Contents/Resources/Licenses/Moz.txt"
cp "$BUILD"/libraries/licenses/* "$ROOT"/Machine/{Linux,VirtualBox}.txt "$APP/Contents/Resources/Licenses/"
python3 "$ROOT/Scripts/check-mavericks.py" "$APP/Contents/MacOS/Moz" "$(newer_sdk)"

(cd "$BUILD" && rm -f Moz.tar.gz && COPYFILE_DISABLE=1 tar -czf Moz.tar.gz Moz.app)
echo "Built $APP"

if [ "${1:-}" = --tests ]; then
    mkdir -p "$BUILD/tests"
    CORE=()
    for file in "$ROOT"/Source/{Core,Player}/*.m; do CORE+=("$OBJECTS/$(basename "$file" .m).o"); done
    mv "$OBJECTS/main.o" "$BUILD/tests/main.o"
    ALL=("$OBJECTS"/*.o)
    compile "$ROOT"/Tests/*.m
    link "$BUILD/tests/MZTests" "$OBJECTS/MZTests.o" "${CORE[@]}"
    link "$BUILD/tests/MZSoloistTest" "$OBJECTS/MZSoloistTest.o" "${CORE[@]}"
    link "$BUILD/tests/MZTour" "$OBJECTS/MZTour.o" "${ALL[@]}"
    rm "$BUILD/tests/main.o"
    echo "Built $BUILD/tests"
fi
