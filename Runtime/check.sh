#!/bin/sh
# Finds out whether the translator calculates correctly on this Mac.  Takes half a minute.
cd "$(dirname "$0")" || exit 1
WORK=$(mktemp -d "${TMPDIR:-/tmp}/moz-check.XXXXXX") || exit 1
trap 'rm -rf "${WORK:?}"' EXIT

echo "OS X $(sw_vers -productVersion 2>/dev/null)"
sysctl machdep.cpu.brand_string machdep.cpu.features machdep.cpu.leaf7_features hw.ncpu hw.memsize 2>/dev/null
for part in check files memory code; do
    case $part in
        check) ../blink -L "$WORK/$part.log" "$PWD/check" ;;
        *) ../blink -L "$WORK/$part.log" "$PWD/streaming" "$part" ;;
    esac > "$WORK/$part.txt" 2>&1 &
    eval "$part=$!"
done
# Something that hangs must not keep the report from being written.
# shellcheck disable=SC2154
(sleep 90; kill -9 "$check" "$files" "$memory" "$code") 2>/dev/null &
watchdog=$!
FAILED=0
for part in check files memory code; do
    eval "wait \$$part"
    result=$?
    if [ $part = check ]; then
        cmp -s expected.txt "$WORK/check.txt" || result=different
    fi
    if [ "$result" = 0 ]; then
        echo "$part: correct"
    else
        FAILED=1
        echo "$part: WRONG ($result)"
        if [ $part = check ]; then diff expected.txt "$WORK/check.txt"; else tail -n 20 "$WORK/$part.txt"; fi
        tail -n 10 "$WORK/$part.log"
    fi
done
kill "$watchdog" 2>/dev/null
wait "$watchdog" 2>/dev/null
exit $FAILED
