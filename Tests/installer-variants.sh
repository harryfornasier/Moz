#!/bin/bash
# Temporary: finds out why Finder shows no background.
cd "$(dirname "$0")/.."
P=build/pictures; mkdir -p $P build/v; mkdir -p build/v/Moz.app
B=build/installer/bin
make() { # NAME PATCH-OF-SETTINGS
    sed 's/^files = .*/files = [defines["app"]]/' Scripts/installer.py > build/v/$1.py; echo "$2" >> build/v/$1.py
    $B/dmgbuild -s build/v/$1.py -D root="$PWD" -D app="$PWD/build/v/Moz.app" $1 build/v/$1.dmg > /dev/null || echo "$1 failed"
}
mkdir -p build/v/one; cp Resources/Installer/background.png build/v/one/bg.png
make VPlain ''
make VPng "background = '$PWD/build/v/one/bg.png'"
make VColor "background = '#ff8800'"
make VArrow "background = 'builtin-arrow'"
sed 's/d\["."\]\["pBBk"\] = background_bmk/pass/' -i.bak $B/../lib/python3*/site-packages/dmgbuild/core.py
make VAlias ''
show() { open "$1"; sleep 5; screencapture -x $P/$2.png; osascript -e 'tell application "Finder" to close every window' & O=$!; sleep 2; kill $O 2>/dev/null; }
hdiutil attach build/Moz.dmg > /dev/null; show /Volumes/Moz v-first; show /Volumes/Moz v-second
for v in VPlain VPng VColor VArrow VAlias; do hdiutil attach build/v/$v.dmg > /dev/null; show /Volumes/$v v-$v; done
curl -fsS -o build/vb.dmg "$(sed -n 's/.*MZVirtualBoxURL = @"\(.*\)";/\1/p' Source/Player/MZSoloist.m)"
hdiutil attach build/vb.dmg > /dev/null; show /Volumes/VirtualBox v-virtualbox
log show --last 2m --predicate 'process == "Finder"' 2>/dev/null | grep -i 'backgr\|bookmark\|alias\|denied' | tail -30
exit 0
