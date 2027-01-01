#!/bin/bash
# Runs the tests on a Mac, after `Scripts/build.sh --tests`.
#
# usage: Tests/run.sh [tests] [tour] [soloist] [install] [single]
#
#   tests      everything but the windows, against mock.py
#   tour       opens the app, clicks through it, and puts pictures into build/pictures
#   soloist    sets up and runs the machine, with stand-ins for VirtualBox and Linux
#   install    opens the VirtualBox in Moz like Moz does, but without installing it
#   single     opens two copies of the app, of which one must quit
set -uo pipefail
cd "$(dirname "$0")/.."
BUILD=$PWD/build
WORK=$(mktemp -d)
FAILED=0
python3 Tests/mock.py 9191 &
MOCK=$!
python3 Tests/sound.py 9192 &
SOUND=$!
# Something that hangs says where, and ends.
(sleep 150; pid=$(pgrep -f "$WORK/Tour.app" | head -1); [ -n "$pid" ] && sample "$pid" 2 -mayDie 2>/dev/null | head -80; pkill -f "$WORK/Tour.app") &
WATCHDOG=$!
trap 'kill $WATCHDOG $MOCK $SOUND 2>/dev/null; wait $MOCK $SOUND 2>/dev/null; rm -rf "$WORK"' EXIT
for _ in $(seq 50); do curl -s http://127.0.0.1:9191/log > /dev/null && break; sleep 0.1; done
[ $# -gt 0 ] || set -- tests tour soloist install single

mocked() {
    "$@" -supportDirectory "$WORK/$RANDOM" -apiURL http://127.0.0.1:9191 -accountsURL http://127.0.0.1:9191 \
        -soloistAddress 127.0.0.1:9191 -soundPort 9192 -certificatePath "$BUILD/libraries/cacert.pem"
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
        soloist)
            export MOZ_VBOXMANAGE=$PWD/Tests/machine/VBoxManage
            HOME_DIRECTORY=$WORK/support/Machine
            mkdir -p "$WORK/support"
            "$BUILD/tests/MZSoloistTest" "$BUILD/Moz.app/Contents/Resources/Machine" "$HOME_DIRECTORY" \
                -certificatePath "$BUILD/libraries/cacert.pem" -supportDirectory "$WORK/support" || FAILED=1
            # The machine turns off after us.
            for _ in $(seq 100); do pgrep -f 'machine\.(sh|py)' > /dev/null || break; sleep 0.1; done
            ! pgrep -lf 'machine\.(sh|py)' || { echo "FAILED: the machine is still running"; FAILED=1; }
            cat "$HOME_DIRECTORY/machine.log" ;;
        install)
            IMAGE=$BUILD/Moz.app/Contents/Resources/Machine/VirtualBox.dmg
            # Like in an app that was downloaded.
            xattr -w com.apple.quarantine "0083;00000000;Safari;" "$IMAGE"
            hdiutil verify "$IMAGE" || FAILED=1
            # In place of the one that asks for the password.  $ANSWER is what the user does.
            mkdir "$WORK/bin"
            # shellcheck disable=SC2016
            printf '%s\n' '#!/bin/bash' 'cat > "$SCRIPT"' 'pkgutil --check-signature "$2" | head -n 4 >&3' '[ -z "$ANSWER" ] || echo "$ANSWER" >&2' \
                '[ -z "$ANSWER" ]' > "$WORK/bin/osascript"
            chmod +x "$WORK/bin/osascript"
            exec 3>&1
            export SCRIPT=$WORK/script.applescript
            for answer in "" "0:1: execution error: User canceled. (-128)" "0:1: execution error: It is broken. (1)"; do
                ANSWER=$answer PATH=$WORK/bin:$PATH "$BUILD/Moz.app/Contents/Resources/Machine/install.sh" "$IMAGE"
                echo "code $?"
            done | tee "$WORK/codes"
            [ "$(grep code "$WORK/codes" | tr '\n' ' ')" = "code 0 code 128 code 1 " ] || FAILED=1
            osacompile -o "$WORK/script.scpt" "$SCRIPT" || FAILED=1
            # Which newer systems have, but not 10.9.
            ! grep -v '^ *--' "$SCRIPT" | grep 'with prompt' || FAILED=1
            # Really installs a package in the same way, as nobody has to type a password here:
            # without the privileges, but with everything else.
            mkdir "$WORK/root" "$WORK/image"
            echo moz > "$WORK/root/moz-install-test"
            pkgbuild --quiet --root "$WORK/root" --identifier moz.test --version 1 --install-location /tmp "$WORK/image/VirtualBox.pkg" || FAILED=1
            hdiutil create -quiet -srcfolder "$WORK/image" "$WORK/test.dmg" || FAILED=1
            # shellcheck disable=SC2016
            printf '%s\n' '#!/bin/bash' 'sed -e "s/ with administrator privileges//" -e "s|\"/usr/sbin/installer|\"/usr/bin/sudo -n /usr/sbin/installer|" | /usr/bin/osascript "$@"' > "$WORK/bin/osascript"
            xattr -w com.apple.quarantine "0083;00000000;Safari;" "$WORK/test.dmg"
            PATH=$WORK/bin:$PATH "$BUILD/Moz.app/Contents/Resources/Machine/install.sh" "$WORK/test.dmg" || FAILED=1
            [ "$(cat /tmp/moz-install-test)" = moz ] || { echo "FAILED: the package is not installed"; FAILED=1; }
            ! hdiutil info | grep moz-install || FAILED=1 ;;
    esac
done
exit $FAILED
