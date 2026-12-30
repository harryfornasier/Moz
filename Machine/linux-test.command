#!/bin/bash
# Plays Spotify through Soloist for Linux, in a small virtual machine of VirtualBox.
# Everything stays in this folder.  "linux-test.command remove" removes the machine again.
cd "$(dirname "$0")" || exit 1
HERE=$PWD
FILES=$HERE/files
VM="Moz Linux Test"
VBOX=${VBOX:-/usr/local/bin/VBoxManage}
LOG=$FILES/log.txt
fail() { echo; echo "Stopped: $1"; exit 1; }
# Runs VirtualBox's tool, and only shows what it says if that fails.
vbox() {
    local output
    output=$("$VBOX" "$@" 2>&1) || { echo "$output"; fail "VirtualBox could not do this: $1"; }
}
state() { "$VBOX" showvminfo "$VM" --machinereadable 2> /dev/null | sed -n 's/^VMState="\(.*\)"/\1/p'; }
turn_off() {
    [ "$(state)" = running ] || return
    "$VBOX" controlvm "$VM" acpipowerbutton > /dev/null 2>&1
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
        [ "$(state)" = running ] || return
        sleep 1
    done
    "$VBOX" controlvm "$VM" poweroff > /dev/null 2>&1
    sleep 2
}

[ -x "$VBOX" ] || fail "VirtualBox is missing. Please install version 5.1.38 first."
case $("$VBOX" --version | tail -n 1) in
5.1.*) ;;
*) echo "Note: this was made for VirtualBox 5.1.38." ;;
esac
if [ "$1" = remove ]; then
    turn_off
    vbox unregistervm "$VM" --delete
    rm -f "$FILES/key-is-set"
    echo "Removed the virtual machine. You can delete this folder now."
    exit
fi
if pgrep -x Moz > /dev/null; then fail "please quit Moz first."; fi
[ "$(state)" = running ] && turn_off

mkdir -p "$FILES/settings" && chmod 700 "$FILES" "$FILES/settings" || fail "could not write in this folder."
KEY=
if [ ! -f "$FILES/key-is-set" ]; then
    echo "Paste your Soloist API key, and press Return. It is not shown, and only Soloist gets it."
    read -rs KEY
    [ -n "$KEY" ] || fail "there was no key."
fi
# The machine reads its settings from a CD.  The key is only on it the first time.
(umask 077; printf 'name=Linux Test\ntone=1\nkey=%s\n' "$KEY" > "$FILES/settings/settings")
rm -f "$FILES/settings.iso"
(umask 077; hdiutil makehybrid -quiet -iso -default-volume-name MOZ_SETTINGS -o "$FILES/settings.iso" "$FILES/settings")
rm -f "$FILES/settings/settings"
[ -f "$FILES/settings.iso" ] || fail "could not make the CD with the settings."

if [ -z "$(state)" ]; then
    echo "Making the virtual machine..."
    vbox createvm --name "$VM" --ostype Debian_64 --basefolder "$FILES" --register
    vbox modifyvm "$VM" --memory 256 --vram 8 --cpus 1 --acpi on --ioapic on --rtcuseutc on --usb off \
        --boot1 dvd --boot2 none --boot3 none --boot4 none --nictype1 82540EM \
        --audio "${AUDIO:-coreaudio}" --audiocontroller ac97 --uart1 0x3F8 4
    vbox createmedium disk --filename "$FILES/disk.vdi" --size 4096
    vbox storagectl "$VM" --name IDE --add ide --controller PIIX4
    vbox storageattach "$VM" --storagectl IDE --port 0 --device 0 --type hdd --medium "$FILES/disk.vdi"
    vbox storageattach "$VM" --storagectl IDE --port 1 --device 0 --type dvddrive --medium "$HERE/moz-linux.iso"
    vbox storageattach "$VM" --storagectl IDE --port 1 --device 1 --type dvddrive --medium "$FILES/settings.iso"
fi
# Your phone finds it in the network that this Mac uses.
CARD=$(route -n get default 2> /dev/null | awk '/interface:/ { print $2 }')
BRIDGE=$("$VBOX" list bridgedifs | sed -n "s/^Name: *\(${CARD:-none}:.*\)/\1/p" | head -n 1)
[ -n "$BRIDGE" ] || fail "could not find out which network this Mac uses."
echo "Using the network of $BRIDGE"
rm -f "$LOG"
vbox modifyvm "$VM" --nic1 bridged --bridgeadapter1 "$BRIDGE" --uartmode1 file "$LOG"

echo "Starting Linux. The first time, it also downloads Soloist from Spotify..."
trap 'STOP=1' INT
vbox startvm "$VM" --type headless
i=0
until grep -a -q -E 'waiting for login|logged in as' "$LOG" 2> /dev/null; do
    i=$((i + 1))
    if [ -n "$STOP" ] || [ $i -gt 180 ] || [ "$(state)" != running ]; then
        turn_off
        echo "== The end of the log"
        tail -n 30 "$LOG"
        fail "Soloist has not started in the virtual machine."
    fi
    sleep 1
done
[ -n "$KEY" ] && grep -a -q 'API key saved' "$LOG" && touch "$FILES/key-is-set"
unset KEY
grep -a -E 'moz: (address|sound)' "$LOG"
echo
echo "Now choose \"Linux Test\" as the device in Spotify on your phone, and play some songs."
echo "Press Control-C here to stop."
while [ -z "$STOP" ] && [ "$(state)" = running ]; do
    sleep 5
    USED=$(ps -axo rss,command | awk '/VBoxHeadless/ && /Moz Linux Test/ && !/awk/ { sum += $1 } END { print int(sum / 1024) }')
done
echo
echo "Stopping..."
turn_off
rm -f "$FILES/settings.iso"
echo "== Result"
grep -a 'moz: ' "$LOG" | tail -n 8
[ "${USED:-0}" -gt 0 ] && echo "The virtual machine used $USED MB of this Mac's memory."
echo "Errors while decoding songs: $(grep -a -c -E 'playbackError: playback_error_audio' "$LOG")"
echo "The whole log is $LOG"
