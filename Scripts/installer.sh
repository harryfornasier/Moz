#!/bin/bash
# Makes build/Moz.dmg, whose window asks to drag Moz into the Applications folder.
# Needs build/Moz.app, a Mac with the developer tools, and Python 3.11 or later.
set -euo pipefail
cd "$(dirname "$0")/.."
TOOLS=build/installer
[ -x "$TOOLS/bin/dmgbuild" ] || {
    python3 -m venv "$TOOLS"
    "$TOOLS/bin/pip" install --quiet --require-hashes --only-binary :all: -r Scripts/installer-requirements.txt
}
"$TOOLS/bin/dmgbuild" -s Scripts/installer.py -D root="$PWD" -D app="$PWD/build/Moz.app" Moz build/Moz.dmg
ls -lh build/Moz.dmg
