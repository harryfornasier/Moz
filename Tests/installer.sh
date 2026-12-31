#!/bin/bash
# Opens build/Moz.dmg like a user does, checks what is in it, and takes a picture.
set -uo pipefail
cd "$(dirname "$0")/.."
FAILED=0
check() { if eval "$2"; then echo "ok: $1"; else echo "FAILED: $1"; FAILED=1; fi; }
hdiutil imageinfo build/Moz.dmg > build/image.txt
check "compressed as 10.9 can read it" "grep -q '^Format: UDZO' build/image.txt"
hdiutil attach build/Moz.dmg
sleep 1
check "uses the file system of 10.9" "diskutil info /Volumes/Moz | grep -E -q 'HFS\+'"
check "has all of Moz" "diff -r build/Moz.app /Volumes/Moz/Moz.app"
check "has the Applications folder" '[ "$(readlink /Volumes/Moz/Applications)" = /Applications ]'
# Dragging it is the same as this.
WORK=$(mktemp -d)
ditto /Volumes/Moz/Moz.app "$WORK/Moz.app"
check "can be copied" '[ -x "$WORK/Moz.app/Contents/MacOS/Moz" ]'
open /Volumes/Moz
sleep 6
mkdir -p build/pictures
screencapture -x build/pictures/installer.png
hdiutil detach /Volumes/Moz
exit $FAILED
