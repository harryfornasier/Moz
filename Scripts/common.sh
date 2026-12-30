# Shared by the build scripts.  Sets up the toolchain for Intel Macs with OS X 10.9.
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BUILD=${MOZ_BUILD_DIR:-$ROOT/build}
MIN=10.9
TARGET=x86_64-apple-macosx$MIN
CC=${CC:-clang}
AR=$(command -v llvm-ar || command -v ar)
RANLIB=$(command -v llvm-ranlib || command -v ranlib)
# Linking for the Mac needs LLVM's linker elsewhere.
LINKER_FLAGS=
[ "$(uname)" = Darwin ] || LINKER_FLAGS=-fuse-ld=lld
JOBS=$(getconf _NPROCESSORS_ONLN)
mkdir -p "$BUILD/downloads"

# download NAME SHA256 URL: puts a file into $BUILD/downloads, and checks it.
download() {
    local file=$BUILD/downloads/$1
    if [ ! -f "$file" ]; then
        echo "Downloading $1" >&2
        curl -fsSL --retry 3 -o "$file.part" "$3"
        mv "$file.part" "$file"
    fi
    if ! python3 - "$file" "$2" <<'PYTHON'
import hashlib, sys
sys.exit(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest() != sys.argv[2])
PYTHON
    then
        echo "error: $file is not the expected file, delete it to try again" >&2
        return 1
    fi
}

# sdk VERSION SHA256: prints the path of a macOS SDK.
sdk() {
    local path=$BUILD/sdk/MacOSX$1.sdk
    if [ ! -d "$path" ]; then
        download "MacOSX$1.sdk.tar.xz" "$2" \
            "https://github.com/phracker/MacOSX-SDKs/releases/download/11.3/MacOSX$1.sdk.tar.xz"
        mkdir -p "$BUILD/sdk"
        tar -xf "$BUILD/downloads/MacOSX$1.sdk.tar.xz" -C "$BUILD/sdk"
    fi
    echo "$path"
}

# The app is built with the SDK of 10.9 itself, so that the compiler and the linker
# refuse everything that is newer.  Set MAVERICKS_SDK if you have it already.
mavericks_sdk() {
    echo "${MAVERICKS_SDK:-$(sdk 10.9 fcf88ce8ff0dd3248b97f4eb81c7909f2cc786725de277f4d05a2b935cc49de0)}"
}

# Blink needs newer headers, and brings its own versions of what 10.9 lacks.
runtime_sdk() {
    echo "${RUNTIME_SDK:-$(sdk 11.3 cd4f08a75577145b8f05245a2975f7c81401d75e9535dcffbb879ee1deefcbf4)}"
}
