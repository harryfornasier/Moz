#!/bin/bash
# Boots moz-linux.iso with devices like those of VirtualBox, and an empty disk.
# Soloist has to get downloaded, and wait for a login.
. "$(dirname "$0")/../Scripts/common.sh"
WORK=$(mktemp -d)
mkdir "$WORK/settings"
printf 'name=Test\nkey=none\ntone=1\n' > "$WORK/settings/settings"
xorriso -as mkisofs -quiet -V MOZ_SETTINGS -o "$WORK/settings.iso" "$WORK/settings" 2> /dev/null
qemu-img create -q -f raw "$WORK/disk.img" 4G
KVM=
[ -w /dev/kvm ] && KVM="-enable-kvm -cpu host"
# shellcheck disable=SC2086
qemu-system-x86_64 -M pc -m 256 $KVM -display none -serial "file:$WORK/log.txt" -boot d \
    -drive "file=$WORK/disk.img,format=raw,if=ide,index=0" \
    -drive "file=$BUILD/moz-linux.iso,if=ide,index=2,media=cdrom,readonly=on" \
    -drive "file=$WORK/settings.iso,if=ide,index=3,media=cdrom,readonly=on" \
    -nic user,model=e1000 -audiodev none,id=a -device AC97,audiodev=a &
QEMU=$!
for _ in $(seq 150); do
    sleep 1
    grep -a -q 'waiting for login' "$WORK/log.txt" && break
done
# It tells its memory use after a minute.
for _ in $(seq 70); do grep -a -q 'moz: memory' "$WORK/log.txt" && break; sleep 1; done
kill $QEMU
cut -c 1-160 "$WORK/log.txt"
grep -a -q 'waiting for login' "$WORK/log.txt" && grep -a -q 'moz: sound: 0' "$WORK/log.txt"
