#!/bin/bash
# Runs the tests on a Mac, after `Scripts/build.sh --tests`.
#
# usage: Tests/run.sh [tests] [tour] [soloist] [streaming] [single]
#
#   tests      everything but the windows, against mock.py
#   tour       opens the app, clicks through it, and puts pictures into build/pictures
#   soloist    downloads Soloist, and runs it with the translator
#   streaming  runs programs that do the same as Soloist does while it plays, with the translator
#   single     opens two copies of the app, of which one must quit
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
[ $# -gt 0 ] || set -- tests tour soloist streaming single

# Runs a Linux program from build/tests/linux.
translated() {
    local name=$1
    shift
    SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt BLINK_OVERLAYS=":$BUILD/Moz.app/Contents/Resources/Soloist/linux" \
        "$BUILD/Moz.app/Contents/Resources/Soloist/blink" -L "$WORK/$name.log" "$@"
}

# Downloads a file from where Soloist gets its music, like it does that: first the start, and
# the rest over the same connection, slower than it could arrive.
download() {
    local url=https://soloist-builds.spotifycdn.com/soloist_release_x86_64.tar.gz linux=$BUILD/tests/linux
    curl -fsS -r 0-6000000 -o "$WORK/expected" "$url" || return
    # shellcheck disable=SC2054
    translated curl "$linux/ld-linux-x86-64.so.2" --library-path "$linux" "$linux/curl" -fsS -m 60 -r 0-131071 "$url" \
        --next -fsS -m 60 --limit-rate 1M -r 131072-6000000 "$url" > "$WORK/actual" || return
    cmp "$WORK/expected" "$WORK/actual" && echo "downloaded $(wc -c < "$WORK/actual") bytes"
}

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
        single)
            # The one that is opened last stays.
            for copy in One Two; do
                cp -R "$BUILD/Moz.app" "$WORK/$copy.app"
                open -n "$WORK/$copy.app"
                sleep 6
            done
            sleep 4
            pgrep -lf "$WORK/.*Contents/MacOS/Moz"
            pgrep -f "$WORK/Two.app/Contents/MacOS/Moz" > /dev/null || { echo "FAILED: the second is not running"; FAILED=1; }
            ! pgrep -f "$WORK/One.app/Contents/MacOS/Moz" > /dev/null || { echo "FAILED: the first is still running"; FAILED=1; }
            pkill -f "$WORK/Two.app/Contents/MacOS/Moz" ;;
        soloist) "$BUILD/tests/MZSoloistTest" "$BUILD/Moz.app/Contents/Resources/Soloist" "$WORK/soloist" \
            -certificatePath "$BUILD/libraries/cacert.pem" -supportDirectory "$WORK/support" || FAILED=1 ;;
        streaming)
            python3 -c 'import time; t = time.time(); [time.sleep(.02) for i in range(30)]; print("late: %.1f ms without the translator" % ((time.time() - t) / 30 * 1000 - 20))'
            "$BUILD/Moz.app/Contents/Resources/Soloist/checks/check.sh" || FAILED=1
            for kind in files memory network code; do
                translated "$kind" "$BUILD/tests/linux/streaming" "$kind" || { FAILED=1; tail -n 40 "$WORK/$kind.log"; }
            done
            download || { FAILED=1; tail -n 40 "$WORK/curl.log"; } ;;
    esac
done
exit $FAILED
