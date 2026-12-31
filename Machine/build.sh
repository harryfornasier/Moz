#!/bin/bash
# Builds moz-linux.iso, a small Linux that only runs Spotify Soloist, for VirtualBox on 10.9.
# Runs as root on Debian or Ubuntu, with:
# kmod cpio mmdebstrap debian-archive-keyring squashfs-tools xorriso isolinux syslinux-common busybox-static
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/../Scripts/common.sh"
mkdir -p "$BUILD/machine"
WORK=$(mktemp -d "$BUILD/machine/XXXXXX")
# Installing takes a while, so this gets used again.  Delete it to get newer packages.
ROOTFS=$BUILD/machine/system
mkdir -p "$WORK/kernel" "$WORK/boot/bin" "$WORK/boot/modules" "$WORK/cd/isolinux"

# As old as VirtualBox 5.1, the last one for 10.9.
KERNEL=4.19.0-27-amd64
download "linux-image-$KERNEL.deb" 78603a85ba4e6348696efd89232487e50963a581609f2975d18ce2a2781bc726 \
    "https://archive.debian.org/debian-security/pool/updates/main/l/linux-signed-amd64/linux-image-4.19.0-27-amd64_4.19.316-1_amd64.deb"
dpkg-deb -x "$BUILD/downloads/linux-image-$KERNEL.deb" "$WORK/kernel"

if [ ! -f "$ROOTFS/moz-packages" ]; then
echo "Installing the system"
mmdebstrap --quiet --variant=minbase \
    --include=busybox-static,curl,ca-certificates,pulseaudio,alsa-utils,e2fsprogs,iproute2,libatomic1,socat \
    --aptopt='APT::Install-Recommends "false"' \
    --dpkgopt='path-exclude=/usr/share/doc/*' --dpkgopt='path-include=/usr/share/doc/*/copyright' \
    --dpkgopt='path-exclude=/usr/share/man/*' --dpkgopt='path-exclude=/usr/share/locale/*' \
    --dpkgopt='path-exclude=/usr/share/info/*' \
    --customize-hook='chroot "$1" useradd --system --home-dir /data/soloist --groups audio moz' \
    --customize-hook='chroot "$1" usermod --append --groups audio pulse' \
    --customize-hook='chroot "$1" dpkg-query -W > "$1/moz-packages"' \
    trixie "$ROOTFS" https://deb.debian.org/debian
fi
mkdir -p "$ROOTFS"/{data,moz,cd}
install -m 755 "$HERE"/{init,command,control,watch,network} "$ROOTFS/moz/"
install -m 644 "$HERE/sound.pa" "$HERE/common" "$ROOTFS/moz/"
# Tells Moz which one it runs.
echo "version $(cat "$HERE"/* | sha256sum | cut -c 1-12)" > "$ROOTFS/etc/moz-version"

echo "Collecting the drivers"
MODULES=$WORK/kernel/lib/modules/$KERNEL
depmod -b "$WORK/kernel" "$KERNEL"
: > "$WORK/boot/modules/order"
# Disk and CD, network, sound and power button as VirtualBox has them, and what the start needs.
for module in ata_piix ahci sd_mod sr_mod isofs loop squashfs overlay ext4 crc32c_generic \
    e1000 af_packet ipv6 snd_intel8x0 snd_hda_intel snd_hda_codec_generic snd_hda_codec_idt button evdev; do
    modprobe -d "$WORK/kernel" -S "$KERNEL" --show-depends "$module" | awk '$1 == "insmod" { print $2 }' |
        while read -r file; do
            name=$(basename "$file")
            [ -f "$WORK/boot/modules/$name" ] && continue
            cp "$file" "$WORK/boot/modules/"
            echo "$name" >> "$WORK/boot/modules/order"
        done
done
install -m 755 "$HERE/boot-init" "$WORK/boot/init"
cp "$ROOTFS/usr/bin/busybox" "$WORK/boot/bin/busybox"
mkdir -p "$WORK"/boot/{proc,sys,dev}

echo "Making the CD"
(cd "$WORK/boot" && find . | cpio --quiet -o -H newc -R 0:0 | gzip -9) > "$WORK/cd/boot.gz"
cp "$WORK/kernel/boot/vmlinuz-$KERNEL" "$WORK/cd/linux"
# Without what was only needed to install the rest.
mksquashfs "$ROOTFS" "$WORK/cd/system.squashfs" -comp xz -noappend -quiet -no-progress -wildcards -e \
    'boot/*' 'var/cache/*' 'var/log/*' 'var/lib/apt/*' 'var/lib/dpkg/*' 'usr/lib/apt' 'usr/lib/dpkg' 'usr/lib/systemd' \
    'usr/lib/x86_64-linux-gnu/perl-base' 'usr/lib/x86_64-linux-gnu/gconv' 'usr/bin/perl*' 'usr/bin/apt*' \
    'usr/bin/dpkg*' 'usr/share/zoneinfo' 'usr/share/perl5'
cp /usr/lib/ISOLINUX/isolinux.bin /usr/lib/syslinux/modules/bios/ldlinux.c32 "$HERE/isolinux.cfg" "$WORK/cd/isolinux/"
xorriso -as mkisofs -quiet -V MOZ_LINUX -o "$BUILD/moz-linux.iso" -b isolinux/isolinux.bin -c isolinux/boot.cat \
    -no-emul-boot -boot-load-size 4 -boot-info-table "$WORK/cd"
ls -lh "$WORK/cd/system.squashfs" "$BUILD/moz-linux.iso"
