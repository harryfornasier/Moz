#!/bin/bash
# Makes build/Moz.dmg, whose window asks to drag Moz into the Applications folder.
# Needs build/Moz.app, and a Mac with the developer tools where Finder may be controlled.
set -euo pipefail
cd "$(dirname "$0")/.."
VOLUME=/Volumes/Moz
[ ! -e $VOLUME ] || { echo "Please eject the disk image \"Moz\" first." >&2; exit 1; }
WORK=$(mktemp -d build/installer.XXXXXX)
trap '[ ! -e "$WORK/open" ] || hdiutil detach -quiet -force $VOLUME; rm -rf "$WORK"' EXIT

mkdir -p "$WORK/content/.background"
ditto build/Moz.app "$WORK/content/Moz.app"
ln -s /Applications "$WORK/content/Applications"
# One picture for ordinary and Retina displays.
tiffutil -cathidpicheck Resources/Installer/background.png Resources/Installer/background@2x.png \
    -out "$WORK/content/.background/picture.tiff" 2> /dev/null
# Both formats can be read by OS X 10.9, unlike what newer systems prefer.
hdiutil create -quiet -srcfolder "$WORK/content" -volname Moz -fs HFS+ -size 160m -format UDRW "$WORK/moz.dmg"
hdiutil attach -quiet -noautoopen "$WORK/moz.dmg"
touch "$WORK/open"

# Finder saves how the window looks.  Files that other tools make for it have no background
# in macOS 15.  The window is near the bottom of the screen, to fit on small ones.
osascript <<'SCRIPT'
with timeout of 60 seconds
    tell application "Finder"
        set height to item 4 of (get bounds of window of desktop)
        tell disk "Moz"
            open
            set current view of container window to icon view
            set toolbar visible of container window to false
            set statusbar visible of container window to false
            set bounds of container window to {200, height - 502, 720, height - 120}
            set options to icon view options of container window
            set arrangement of options to not arranged
            set icon size of options to 128
            set text size of options to 13
            set background picture of options to file ".background:picture.tiff"
            set position of item "Moz.app" of container window to {135, 190}
            set position of item "Applications" of container window to {385, 190}
            close
            open
            update without registering applications
            delay 2
            close
        end tell
    end tell
end timeout
SCRIPT
for _ in $(seq 20); do [ ! -s $VOLUME/.DS_Store ] || break; sleep 0.5; done
[ -s $VOLUME/.DS_Store ] || { echo "Finder has not saved the window." >&2; exit 1; }
# Finder removes this if it is there earlier.
cp Resources/Moz.icns $VOLUME/.VolumeIcon.icns
SetFile -c icnC $VOLUME/.VolumeIcon.icns
SetFile -a C $VOLUME
sync
sleep 1
rm -rf $VOLUME/.Trashes $VOLUME/.fseventsd
for _ in 1 2 3 4 5; do
    ! hdiutil detach -quiet $VOLUME || { rm "$WORK/open"; break; }
    sleep 2
done
[ ! -e "$WORK/open" ]
hdiutil convert -quiet -ov "$WORK/moz.dmg" -format UDZO -imagekey zlib-level=9 -o build/Moz.dmg
ls -lh build/Moz.dmg
