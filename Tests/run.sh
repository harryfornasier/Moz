#!/bin/bash
# Runs the tests on a Mac, after `Scripts/build.sh --tests`.
#
# usage: Tests/run.sh [tests] [tour] [soloist]
#
#   tests      everything but the windows, against mock.py
#   tour       opens the app, clicks through it, and puts pictures into build/pictures
#   soloist    downloads Soloist, and runs it with the translator
set -uo pipefail
cd "$(dirname "$0")/.."
BUILD=$PWD/build
WORK=$(mktemp -d)
FAILED=0
python3 Tests/mock.py 9191 &
MOCK=$!
# Something that hangs says where, and ends.
(sleep 150; pid=$(pgrep -f "$WORK/Tour.app" | head -1); [ -n "$pid" ] && sample "$pid" 2 -mayDie 2>/dev/null | head -80; pkill -f "$WORK/Tour.app") &
WATCHDOG=$!
trap 'kill $WATCHDOG $MOCK 2>/dev/null; wait $MOCK 2>/dev/null; rm -rf "$WORK"' EXIT
for _ in $(seq 50); do curl -s http://127.0.0.1:9191/log > /dev/null && break; sleep 0.1; done
[ $# -gt 0 ] || set -- tests tour soloist

mocked() {
    "$@" -supportDirectory "$WORK/$RANDOM" -apiURL http://127.0.0.1:9191 -accountsURL http://127.0.0.1:9191 \
        -soloistAddress 127.0.0.1:9191 -certificatePath "$BUILD/libraries/cacert.pem"
}

for part in "$@"; do
    echo "== $part"
    case $part in
        tests) mocked "$BUILD/tests/MZTests" || FAILED=1 ;;
        tour)
            rm -rf "$BUILD/pictures" "$WORK/Tour.app"
            mkdir -p "$BUILD/pictures"
            cp -R "$BUILD/Moz.app" "$WORK/Tour.app"
            cp "$BUILD/tests/MZTour" "$WORK/Tour.app/Contents/MacOS/Moz"
            mocked "$WORK/Tour.app/Contents/MacOS/Moz" -pictures "$BUILD/pictures" -ApplePersistenceIgnoreState YES 2>&1 | tee "$WORK/tour.log"
            curl -s http://127.0.0.1:9191/log | head -c 3000; echo
            grep -q '^0 failures' "$WORK/tour.log" || FAILED=1 ;;
        soloist) "$BUILD/tests/MZSoloistTest" "$BUILD/Moz.app/Contents/Resources/Soloist" "$WORK/soloist" \
            -certificatePath "$BUILD/libraries/cacert.pem" -supportDirectory "$WORK/support" || FAILED=1 ;;
    esac
done
exit $FAILED
