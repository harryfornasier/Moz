#!/bin/bash
# Runs the Linux machine with Spotify Soloist in VirtualBox, until our standard input
# closes.  That also happens when Moz ends in any other way than quitting, so nothing goes
# on playing.  Moz starts this, and reads HOME_DIRECTORY/problem if it fails.
#
# usage: machine.sh HOME_DIRECTORY CD PLAYER_PORT COMMAND_PORT SOUND_PORT
#
# The machine has settings and a VirtualBox service of its own, so it neither shows up in
# the window of VirtualBox, nor gets in the way of other machines.
HOME_DIRECTORY=$1
CD=$2
PLAYER_PORT=$3
COMMAND_PORT=$4
SOUND_PORT=$5
VM=Moz
DISK=$HOME_DIRECTORY/disk.vdi
LOG=$HOME_DIRECTORY/linux.log
export VBOX_USER_HOME=$HOME_DIRECTORY/VirtualBox
VBOX_IPC_SOCKETID=moz-$(id -u)
export VBOX_IPC_SOCKETID
# Moz would wait for VirtualBox's service otherwise.
exec 3<&0 < /dev/null
trap '' HUP INT PIPE

VBOX=${MOZ_VBOXMANAGE:-/usr/local/bin/VBoxManage}
[ -x "$VBOX" ] || VBOX=/Applications/VirtualBox.app/Contents/MacOS/VBoxManage
rm -f "$HOME_DIRECTORY/problem"
fail() {
    echo "problem: $1"
    echo "$1" > "$HOME_DIRECTORY/problem"
    exit 1
}
# Runs VirtualBox's tool, and explains if that fails.
vbox() {
    local output
    output=$("$VBOX" "$@" 2>&1) && return
    echo "$output"
    fail "VirtualBox says: $(echo "$output" | sed -n 's/^VBoxManage: error: //p' | head -n 1)"
}
# The process of the machine, if it runs.
process() {
    # shellcheck disable=SC2009
    ps -axww -o pid= -o command= | grep '[V]BoxHeadless' | grep -e "$ID" | awk '{ print $1; exit }'
}
is_alive() { ps -p "$1" > /dev/null 2>&1; }

# turn_off PROCESS: like its power button does it, and by force if that does not help.
turn_off() {
    local i
    "$VBOX" controlvm "$VM" acpipowerbutton > /dev/null 2>&1
    for ((i = 0; i < 60; i++)); do
        is_alive "$1" || return 0
        # It may have been too early for the button.
        [ $((i % 12)) != 11 ] || "$VBOX" controlvm "$VM" acpipowerbutton > /dev/null 2>&1
        sleep 0.25
    done
    echo "turning off by force"
    "$VBOX" controlvm "$VM" poweroff > /dev/null 2>&1
    for ((i = 0; i < 40; i++)); do
        is_alive "$1" || return 0
        sleep 0.25
    done
    return 1
}

# Everything that VirtualBox knows about the machine follows from this script, so it gets
# made again when that changes.  Only the disk stays, and what tells the machine from others.
make_machine() {
    echo "making the machine"
    if [ -n "$ID" ]; then
        "$VBOX" storageattach "$VM" --storagectl IDE --port 0 --device 0 --medium none
        "$VBOX" storageattach "$VM" --storagectl IDE --port 1 --device 0 --medium none
        vbox unregistervm "$VM" --delete
    fi
    if [ ! -f "$HOME_DIRECTORY/address" ]; then
        # The first half is the one of VirtualBox.
        printf '080027%s\n' "$(uuidgen | tr -d - | cut -c 1-6)" > "$HOME_DIRECTORY/address"
    fi
    vbox createvm --name "$VM" --ostype Debian_64 --basefolder "$VBOX_USER_HOME/Machines" --register
    vbox modifyvm "$VM" --memory 256 --vram 8 --cpus 1 --acpi on --ioapic on --rtcuseutc on --usb off \
        --boot1 dvd --boot2 none --boot3 none --boot4 none --vrde off \
        --audio "${MOZ_AUDIO:-coreaudio}" --audiocontroller ac97 --uart1 0x3F8 4 --uartmode1 file "$LOG" \
        --nictype1 82540EM --macaddress1 "$(cat "$HOME_DIRECTORY/address")" \
        --nic2 nat --nictype2 82540EM --natnet2 10.0.2.0/24 \
        --natpf2 "player,tcp,127.0.0.1,1,10.0.2.15,9090" --natpf2 "commands,tcp,127.0.0.1,2,10.0.2.15,9091" \
        --natpf2 "sound,tcp,127.0.0.1,3,10.0.2.15,9092"
    [ -f "$DISK" ] || vbox createmedium disk --filename "$DISK" --size 4096
    vbox storagectl "$VM" --name IDE --add ide --controller PIIX4
    vbox storageattach "$VM" --storagectl IDE --port 0 --device 0 --type hdd --medium "$DISK"
    vbox storageattach "$VM" --storagectl IDE --port 1 --device 0 --type dvddrive --medium "$CD"
    echo "$WANTED" > "$HOME_DIRECTORY/made"
}
find_id() { ID=$("$VBOX" showvminfo "$VM" --machinereadable 2> /dev/null | sed -n 's/^UUID="\(.*\)"/\1/p'); }

# Sets NETWORK to what VirtualBox calls the network card that this Mac uses, if any.
CARD=
NETWORK=
find_network() {
    local card
    card=$(route -n get default 2> /dev/null | awk '/interface:/ { print $2 }')
    case $card in
    en*) ;;
    *)
        # Through a VPN, for example, where no phone is.  So this takes the first card that is connected.
        for card in $(ifconfig -l 2> /dev/null) ''; do
            case $card in en*) ifconfig "$card" | grep -q 'status: active' && ifconfig "$card" | grep -q 'inet ' && break ;; esac
        done ;;
    esac
    # Asking VirtualBox takes longer, so only does that if it has changed.
    [ -n "$card" ] && [ "$card" != "$CARD" ] || return
    CARD=$card
    NETWORK=$("$VBOX" list bridgedifs 2> /dev/null | sed -n -e "s/^Name: *\($card:.*\)/\1/p" -e "s/^Name: *\($card\)\$/\1/p" | head -n 1)
}

date
[ -x "$VBOX" ] || fail "VirtualBox is missing. Please set up playback in the preferences."
[ -f "$CD" ] || fail "This copy of Moz is incomplete. Please download it again."
mkdir -p "$VBOX_USER_HOME" || fail "Could not write to $HOME_DIRECTORY."
"$VBOX" --version | tail -n 1
find_id
if [ -n "$ID" ]; then
    # Another Moz that has just quit, or one that has crashed.
    OLD=$(process)
    [ -z "$OLD" ] || turn_off "$OLD" || fail "The machine with Spotify Soloist does not stop. Please restart your Mac."
fi
WANTED=$(cksum < "$0"; echo "$CD")
if [ -z "$ID" ] || [ ! -f "$DISK" ] || [ "$(cat "$HOME_DIRECTORY/made" 2> /dev/null)" != "$WANTED" ]; then
    make_machine
    find_id
fi
find_network
USED=$NETWORK
[ ! -f "$LOG" ] || mv -f "$LOG" "$HOME_DIRECTORY/linux.old.log"
if [ -n "$USED" ]; then
    echo "network: $USED"
    vbox modifyvm "$VM" --nic1 bridged --bridgeadapter1 "$USED"
else
    echo "no network"
    vbox modifyvm "$VM" --nic1 null
fi
vbox modifyvm "$VM" --natpf2 delete player --natpf2 delete commands --natpf2 delete sound \
    --natpf2 "player,tcp,127.0.0.1,$PLAYER_PORT,10.0.2.15,9090" \
    --natpf2 "commands,tcp,127.0.0.1,$COMMAND_PORT,10.0.2.15,9091" \
    --natpf2 "sound,tcp,127.0.0.1,$SOUND_PORT,10.0.2.15,9092"
vbox startvm "$VM" --type headless
for _ in 1 2 3 4 5 6 7 8 9 10; do
    MACHINE=$(process)
    [ -z "$MACHINE" ] || break
    sleep 0.3
done
[ -n "$MACHINE" ] || fail "The machine with Spotify Soloist has ended right after its start."
echo "started as process $MACHINE"

# Waits for Moz, which never writes anything.
cat <&3 > /dev/null &
MOZ=$!
exec 3<&-
trap 'kill $MOZ 2> /dev/null' TERM
i=0
while is_alive "$MOZ"; do
    if ! is_alive "$MACHINE"; then
        kill "$MOZ"
        fail "The machine with Spotify Soloist has stopped unexpectedly."
    fi
    sleep 1
    i=$((i + 1))
    [ $((i % 5)) = 0 ] || continue
    # Follows the Mac from Wi-Fi to a cable, and back.
    find_network
    if [ -n "$NETWORK" ] && [ "$NETWORK" != "$USED" ]; then
        echo "network: $NETWORK"
        "$VBOX" controlvm "$VM" nic1 bridged "$NETWORK" && USED=$NETWORK
    fi
done
echo "stopping"
turn_off "$MACHINE"
