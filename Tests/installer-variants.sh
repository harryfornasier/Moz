#!/bin/bash
# Temporary: finds out why Finder shows no background.
cd "$(dirname "$0")/.."
sw_vers
P=build/pictures; mkdir -p $P build/v/Moz.app build/v/one; B=build/installer/bin
CORE=$(ls $B/../lib/python3*/site-packages/dmgbuild/core.py)
show() { open "$1"; sleep 5; screencapture -x $P/$2.png; osascript -e 'tell application "Finder" to close every window' & O=$!; sleep 2; kill $O 2>/dev/null; }
make() {
    cp Scripts/installer.py build/v/$1.py
    $B/dmgbuild -s build/v/$1.py -D root="$PWD" -D app="$PWD/build/v/Moz.app" $1 build/v/$1.dmg > /dev/null || echo "$1 failed"
}
cp "$CORE" build/core.py
# In a folder.
sed 's|path_in_image = os.path.join(mount_point, ".background" + kind)|os.makedirs(os.path.join(mount_point, ".background"), exist_ok=True); path_in_image = os.path.join(mount_point, ".background", "picture" + kind)|' build/core.py > "$CORE"
make WFolder
sed 's/d\["."\]\["pBBk"\] = background_bmk/pass/' -i.bak "$CORE"
make WFolderAlias
cp build/core.py "$CORE"
# By Finder.
tiffutil -cathidpicheck Resources/Installer/background.png Resources/Installer/background@2x.png -out build/v/one/picture.tiff
hdiutil create -quiet -ov -size 20m -fs HFS+ -volname WFinder build/v/rw.dmg
hdiutil attach -noautoopen build/v/rw.dmg > /dev/null
V=/Volumes/WFinder; cp -R build/v/Moz.app $V/; ln -s /Applications $V/Applications; mkdir $V/.background; cp build/v/one/picture.tiff $V/.background/
cat > build/v/f.applescript <<'A'
tell application "Finder"
    tell disk "WFinder"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 200, 720, 582}
        set o to the icon view options of container window
        set arrangement of o to not arranged
        set icon size of o to 128
        set background picture of o to file ".background:picture.tiff"
        set position of item "Moz.app" of container window to {135, 190}
        set position of item "Applications" of container window to {385, 190}
        close
        open
        update without registering applications
        delay 3
    end tell
end tell
A
osascript build/v/f.applescript & O=$!; for _ in $(seq 25); do kill -0 $O 2>/dev/null || break; sleep 1; done; kill $O 2>/dev/null
screencapture -x $P/w-set.png; sync; sleep 2
cp $V/.DS_Store $P/finder-dsstore.png
hdiutil detach $V; hdiutil convert -quiet build/v/rw.dmg -format UDZO -o build/v/WFinder.dmg
for v in WFolder WFolderAlias WFinder; do hdiutil attach build/v/$v.dmg > /dev/null; show /Volumes/$v w-$v; done
cp /Volumes/WFolder/.DS_Store $P/folder-dsstore.png
osascript -e 'tell application "Finder" to get background picture of icon view options of (open disk "WFolder")' & sleep 5
exit 0
