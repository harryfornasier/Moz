#!/bin/bash
# Installs VirtualBox from its disk image, after asking for the password of the Mac once.
# usage: install.sh IMAGE
WORK=$(mktemp -d "${TMPDIR:-/tmp}/moz-install.XXXXXX") || exit 1
trap 'hdiutil detach -quiet -force "$WORK" 2> /dev/null; rmdir "$WORK"' EXIT
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$WORK" "$1" || { echo "Could not open the download." >&2; exit 1; }
# This shows the usual window of OS X that asks for a password.
ERROR=$(osascript - "$WORK/VirtualBox.pkg" 2>&1 > /dev/null <<'SCRIPT'
on run arguments
    tell me to activate
    set command to "/usr/sbin/installer -pkg " & quoted form of (item 1 of arguments) & " -target /"
    do shell script command with prompt "Moz needs to install VirtualBox to play music." with administrator privileges
end run
SCRIPT
) && exit 0
case $ERROR in
*-128*) exit 128 ;;
esac
echo "$ERROR" | sed 's/^[0-9:]*: execution error: //' >&2
exit 1
