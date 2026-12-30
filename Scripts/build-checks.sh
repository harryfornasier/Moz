#!/bin/bash
# Builds build/checks: Linux programs that show whether the translator works on a Mac, and
# what they print on a real processor.  Only Linux can build them.
set -euo pipefail
# shellcheck source=common.sh
source "$(dirname "$0")/common.sh"
RESULT=$BUILD/checks
STAMP=$(cat "$ROOT/Runtime/check.c" "$ROOT/Runtime/check.sh" "$ROOT/Tests/linux/streaming.c" "$0" | cksum)
[ "$(cat "$RESULT.stamp" 2>/dev/null)" != "$STAMP" ] || exit 0

WORK=$(mktemp -d "$BUILD/checks.XXXXXX")
trap 'rm -rf "${WORK:?}"' EXIT
mkdir "$WORK/out" "$WORK/objects"
tar -xf "$BUILD"/downloads/mbedtls-*.tar.bz2 -C "$WORK"
(
    cd "$WORK"/mbedtls-*
    printf '%s\0' library/*.c | WORK="$WORK" xargs -0 -P "$JOBS" -I {} sh -c '
        cc -O2 -w -Iinclude -c "$1" -o "$WORK/objects/$(basename "$1" .c).o"' _ {}
    ar rcs "$WORK/ciphers.a" "$WORK"/objects/*.o
    cc -O2 -Wall -Werror -mno-red-zone -static -pthread -s -Iinclude -o "$WORK/out/check" "$ROOT/Runtime/check.c" "$WORK/ciphers.a"
)
cc -O1 -static -pthread -Wall -Werror -s -o "$WORK/out/streaming" "$ROOT/Tests/linux/streaming.c"
cp "$ROOT/Runtime/check.sh" "$WORK/out/"
"$WORK/out/check" > "$WORK/out/expected.txt"
rm -rf "$RESULT"
mv "$WORK/out" "$RESULT"
echo "$STAMP" > "$RESULT.stamp"
echo "Built $RESULT"
