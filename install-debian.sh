#!/usr/bin/env bash

# Tested in a VirtualBox VM (UEFI, Secure Boot,
# dual-boot layout) on 2026-12-30: boots to the LUKS
# prompt and login. Not yet run on a real disk.
#
# Install Debian 13 "trixie": partition the disk, set up LUKS
# and Btrfs, bootstrap the base system with mmdebstrap and
# install systemd-boot with the signed shim chain.
#
# Corrected from the reference VM install with Debian's
# own installer (expert mode, systemd-boot chosen there):
# ESP contents, loader entries, fstab, crypttab and the
# shim chain below match what that installer produced.
#
# Run as root in a Debian live system booted in UEFI mode,
# from the folder holding system.conf and disk.conf, after
# editing those files. The disk named in disk.conf is
# erased without asking.
#
# Based on appendix D.3 of the Debian installation manual
# (installing without the menu-driven installer), with
# mmdebstrap in place of debootstrap: it resolves with
# apt itself, takes the deb822 sources file as it is and
# installs the standard package set in one pass. No Arch
# utilities, no sbctl, no own Secure
# Boot keys, no UKIs built by hand: Secure Boot here is
# Debian's signed shim chain-loading Debian's signed
# systemd-boot, and the kernel is Debian's signed kernel.
#
# If the script stops in the middle, the target stays
# mounted. Undo it by hand with:
#   umount -R /mnt
#   cryptsetup close cryptroot

# Set protections for the following script
set -euo pipefail

# The chroot inherits the live system's locale, which
# does not exist in the target yet. C.UTF-8 always
# exists and keeps perl quiet during the whole install.
export LANG=C.UTF-8 LC_ALL=C.UTF-8
unset LANGUAGE

source ./system.conf
source ./disk.conf

# Check that the required variables are set and valid
[[
    -n "$FULLNAME" &&
    -n "$USERNAME" &&
    -n "$USER_PASSWORD" &&
    -n "$LUKS_PASSWORD" &&
    -n "$HOSTNAME" &&
    -n "$LOCALE" &&
    -n "$TIMEZONE" &&
    -n "$DISK" &&
    ( "$DUAL_BOOT" == "true" || "$DUAL_BOOT" == "false" )
]] || exit 1

# Root
if [[ "$(id -u)" != "0" ]]; then
    exit 1
fi

# UEFI
if [[ "$(cat /sys/firmware/efi/fw_platform_size 2>/dev/null)" != "64" ]]; then
    exit 1
fi

# Ping
if ! ping -c 4 deb.debian.org >/dev/null 2>&1; then
    exit 1
fi

# Tools on the live system. The live system is Debian, so
# this is apt, and mmdebstrap lays down the base system.
LIVE_PACKAGES=(
    mmdebstrap
    cryptsetup
    btrfs-progs
    dosfstools
    gdisk
    ntfs-3g
    systemd-timesyncd
    ca-certificates
)

# Drop the live medium itself as an apt source. It
# only makes apt complain that its Version value
# changed from '13' to "'13'", and everything needed
# comes from the network anyway.
grep -rl '/run/live/medium' /etc/apt/sources.list /etc/apt/sources.list.d 2>/dev/null | xargs -r sed -i '\|/run/live/medium|d'

apt-get update
apt-get install -y "${LIVE_PACKAGES[@]}"

# Sync the clock. A wrong clock breaks package
# signatures. The live image ships no NTP service,
# which is why systemd-timesyncd is installed above:
# without it, timedatectl answers "NTP not supported".
timedatectl set-ntp true

# Partitioning
# Show the disk that is about to be erased.
lsblk -d -o NAME,MODEL,SIZE "$DISK"

BOOT="${DISK}1"
ROOT="${DISK}2"

if [[ "$DUAL_BOOT" == "true" ]]; then
    # ESP of 1 GiB, then Linux and Windows in equal halves
    # of what is left, a 16 MiB MSR before Windows and a
    # 1 GiB Windows recovery partition at the end.
    DISK_MIB=$(( $(blockdev --getsize64 "$DISK") / 1024 / 1024 ))
    HALF_MIB=$(( (DISK_MIB - 2048 - 16 - 2) / 2 ))

    WINDOWS="${DISK}4"
    RECOVERY="${DISK}5"

    sgdisk -o \
        -n1:0:+1G -t1:EF00 \
        -n2:0:+"${HALF_MIB}"M -t2:8309 \
        -n3:0:+16M -t3:0C01 \
        -n4:0:+"${HALF_MIB}"M -t4:0700 \
        -n5:0:+1G -t5:2700 \
        -A 5:set:0 \
        -A 5:set:63 \
        -p "$DISK"
else
    # ESP of 1 GiB, Linux takes the rest of the disk.
    sgdisk -o \
        -n1:0:+1G -t1:EF00 \
        -n2:0:0 -t2:8309 \
        -p "$DISK"
fi

# Make the kernel re-read the partition table.
# partprobe would do this, but parted is not in the
# live image; blockdev is, from util-linux.
blockdev --rereadpt "$DISK"
udevadm settle

# Cryptsetup
# LUKS2, named cryptroot. The sector size is forced to
# 4096: the 1 TB SATA SSD reports 512.
LUKS_NAME="cryptroot"

echo -n "$LUKS_PASSWORD" | cryptsetup -q luksFormat -d - --type luks2 --sector-size 4096 "$ROOT"
echo -n "$LUKS_PASSWORD" | cryptsetup -q open -d - --allow-discards --persistent "$ROOT" "$LUKS_NAME"

LUKS_DEVICE="/dev/mapper/${LUKS_NAME}"
LUKS_UUID=$(cryptsetup luksUUID "$ROOT")

# Formatting
mkfs.fat -F 32 "$BOOT"
mkfs.btrfs "$LUKS_DEVICE"

if [[ "$DUAL_BOOT" == "true" ]]; then
    mkfs.ntfs -f "$WINDOWS"
    mkfs.ntfs -f "$RECOVERY"
fi

# Create the Btrfs subvolumes. The Debian installer
# creates a single @rootfs subvolume; this script keeps
# the Arch layout, with @ as the root subvolume.
MOUNTPOINT="/mnt"

mount "$LUKS_DEVICE" "$MOUNTPOINT"

BTRFS_SUBVOLUMES=(
    @:
    @home:/home
    @cache:/var/cache
    @flatpak:/var/lib/flatpak
    @log:/var/log
    @.snapshots:/.snapshots
)

for ITEM in "${BTRFS_SUBVOLUMES[@]}"; do
    btrfs subvolume create "$MOUNTPOINT/${ITEM%%:*}"
done

umount "$MOUNTPOINT"

# Mount the subvolumes and the ESP. The installer
# mounts the ESP at /boot/efi; this script mounts it
# at /boot, like the Arch scripts, so the paths read
# /boot/EFI and /boot/loader instead of repeating efi.
# bootctl and the systemd-boot package hooks look for
# the ESP at /efi, /boot and /boot/efi, in that order,
# and the shim integration asks bootctl where it is,
# so /boot is a supported place, not a hack.
BTRFS_OPTIONS="noatime,compress=zstd:5"

for ITEM in "${BTRFS_SUBVOLUMES[@]}"; do
    mount -m -o "$BTRFS_OPTIONS",subvol="${ITEM%%:*}" "$LUKS_DEVICE" "${MOUNTPOINT}${ITEM#*:}"
done

mount -m -o umask=0077 "$BOOT" "$MOUNTPOINT/boot"

# Bootstrap the base system. mmdebstrap takes the
# debian.sources file from this folder as its mirror
# definition, so the installed system is born with
# deb822 sources -- trixie, trixie-updates and
# trixie-security, all four components, https -- and
# nothing has to be rewritten or removed afterwards.
# The installer still writes the classic sources.list;
# forcing deb822 is a choice of this script. The
# standard variant is the "standard system utilities"
# set from the installer, and debconf-utils comes
# along now so the preseeding below needs no separate
# install. ca-certificates is included by mmdebstrap
# itself when it sees an https mirror.
# --skip=check/empty: the target already holds the
# mounted subvolumes and the ESP, so it is not empty
# and mmdebstrap would refuse it. Skipping the check
# lets the bootstrap write straight into each
# subvolume, where the files belong.
mmdebstrap \
    --skip=check/empty \
    --arch=amd64 \
    --variant=standard \
    --include=debconf-utils \
    trixie \
    "$MOUNTPOINT" \
    ./debian.sources

# Fstab, written by hand. No subvolid=, so a snapshot
# rollback is not tied to a numeric subvolume id.
BTRFS_UUID=$(blkid -s UUID -o value "$LUKS_DEVICE")
BOOT_UUID=$(blkid -s UUID -o value "$BOOT")

cat > "$MOUNTPOINT/etc/fstab" <<EOF
UUID=$BTRFS_UUID / btrfs $BTRFS_OPTIONS,subvol=@ 0 0
UUID=$BTRFS_UUID /home btrfs $BTRFS_OPTIONS,subvol=@home 0 0
UUID=$BTRFS_UUID /var/cache btrfs $BTRFS_OPTIONS,subvol=@cache 0 0
UUID=$BTRFS_UUID /var/lib/flatpak btrfs $BTRFS_OPTIONS,subvol=@flatpak 0 0
UUID=$BTRFS_UUID /var/log btrfs $BTRFS_OPTIONS,subvol=@log 0 0
UUID=$BTRFS_UUID /.snapshots btrfs $BTRFS_OPTIONS,subvol=@.snapshots 0 0
UUID=$BOOT_UUID /boot vfat umask=0077 0 1
EOF

# Crypttab: what the initramfs unlocks at boot, in
# the shape the installer writes: luks,discard and
# x-initrd.attach, so systemd attaches the volume
# already in the initrd. The discard here is what lets
# fstrim pass through LUKS; it is not the synchronous
# discard mount option.
cat > "$MOUNTPOINT/etc/crypttab" <<EOF
$LUKS_NAME UUID=$LUKS_UUID none luks,discard,x-initrd.attach
EOF

# Kernel command line, written before any kernel is
# installed. The systemd-boot package hooks read
# /etc/kernel/cmdline when they copy a kernel onto the
# ESP and write its loader entry; without this file they
# would fall back to the live system's /proc/cmdline.
# The reference VM confirmed both halves: the installer
# writes this same file, and a kernel update through
# apt creates the new loader entry alone.
mkdir -p "$MOUNTPOINT/etc/kernel"

echo "root=UUID=$BTRFS_UUID rootflags=subvol=@" > "$MOUNTPOINT/etc/kernel/cmdline"

# Hostname and hosts
echo "$HOSTNAME" > "$MOUNTPOINT/etc/hostname"

cat > "$MOUNTPOINT/etc/hosts" <<EOF
# IPv4
127.0.0.1  localhost
127.0.1.1  $HOSTNAME.localdomain $HOSTNAME

# IPv6
::1        localhost ip6-localhost ip6-loopback
ff02::1    ip6-allnodes
ff02::2    ip6-allrouters
EOF

# Network inside the chroot: borrow the live system's
# resolver until NetworkManager owns the installed one.
cp --dereference /etc/resolv.conf "$MOUNTPOINT/etc/resolv.conf"

# Bind mounts for the chroot, EFI variables included:
# the systemd-boot package writes its EFI boot entry
# when it is installed, and that needs efivars.
mount --bind /dev "$MOUNTPOINT/dev"
mount --bind /dev/pts "$MOUNTPOINT/dev/pts"
mount -t proc proc "$MOUNTPOINT/proc"
mount -t sysfs sysfs "$MOUNTPOINT/sys"
mount -t efivarfs efivarfs "$MOUNTPOINT/sys/firmware/efi/efivars"
mount --bind /run "$MOUNTPOINT/run"

# Machine id first: kernel-install names the entry
# directory on the ESP after it.
chroot "$MOUNTPOINT" systemd-machine-id-setup

# Packages, part one: everything that must already be
# in place when the kernel arrives. The systemd-boot
# hooks (kernel postinst and initramfs post-update) are
# what copy kernel and initrd to the ESP and write the
# loader entry, so the bootloader goes in before the
# kernel, not after.
# Secure Boot chain: shim-signed (Microsoft-signed shim)
# chain-loads systemd-boot-efi-amd64-signed (Debian-signed
# systemd-boot). No GRUB anywhere: the systemd-boot
# integration is a no-op while GRUB is installed.
# The reference VM confirmed this chain, Secure Boot
# on: firmware to EFI/debian/shimx64.efi to
# EFI/systemd/systemd-bootx64.efi, no GRUB package.
# TODO: initramfs-tools against dracut is still open.
# This draft keeps Debian's default, initramfs-tools,
# with cryptsetup-initramfs for the LUKS unlock.
# Unlocking LUKS by TPM would force dracut, because
# initramfs-tools does not understand tpm2-device.
# Fetch the package lists inside the chroot.
# mmdebstrap cleans /var/lib/apt/lists when it
# finishes, so without this the apt below knows no
# package at all.
chroot "$MOUNTPOINT" apt-get update

# Timezone, locale and keyboard the Debian way: answer
# the debconf questions before the packages arrive, and
# their own configuration writes /etc/timezone,
# /etc/localtime, /etc/locale.gen, /etc/default/locale
# and /etc/default/keyboard, with /etc/vconsole.conf as
# a symlink to the keyboard file. No hand-written
# copies to drift from what dpkg-reconfigure would do.
# The installer does not offer US international; the
# intl variant here is the whole point of preseeding.
chroot "$MOUNTPOINT" debconf-set-selections <<EOF
tzdata tzdata/Areas select ${TIMEZONE%%/*}
tzdata tzdata/Zones/${TIMEZONE%%/*} select ${TIMEZONE#*/}
locales locales/locales_to_be_generated multiselect $LOCALE UTF-8, en_US.UTF-8 UTF-8
locales locales/default_environment_locale select $LOCALE
keyboard-configuration keyboard-configuration/modelcode string pc86
keyboard-configuration keyboard-configuration/layoutcode string us
keyboard-configuration keyboard-configuration/variantcode string intl
keyboard-configuration keyboard-configuration/xkb-keymap select us(intl)
unattended-upgrades unattended-upgrades/enable_auto_updates boolean true
EOF

chroot "$MOUNTPOINT" env DEBIAN_FRONTEND=noninteractive apt-get install -y \
    systemd-boot \
    shim-signed \
    systemd-boot-efi-amd64-signed \
    efibootmgr \
    cryptsetup \
    cryptsetup-initramfs \
    btrfs-progs \
    btrfsmaintenance \
    dosfstools \
    sudo \
    network-manager \
    systemd-timesyncd \
    locales \
    tzdata \
    console-setup \
    keyboard-configuration \
    vim \
    nano \
    unattended-upgrades

# The preseeded answers lose to the files already on
# disk: tzdata reads the /etc/localtime symlink (UTC,
# from the bootstrap) and locales reads the existing
# /etc/locale.gen, and both overwrite the debconf
# answers with what they find. Remove the files and
# reconfigure, so each package writes them again from
# the preseed. Before the kernel, so the initramfs is
# built with the right keyboard for the LUKS prompt.
rm -f "$MOUNTPOINT"/etc/{localtime,timezone,locale.gen} \
      "$MOUNTPOINT"/etc/default/{locale,keyboard}

for PKG in tzdata locales keyboard-configuration; do
    chroot "$MOUNTPOINT" dpkg-reconfigure -f noninteractive "$PKG"
done

# Packages, part two: kernel, microcode and firmware.
# amd64-microcode comes from non-free-firmware.
# The NVIDIA driver is not here: it belongs to a later
# setup script, like the desktop (Umbriel, Noctalia,
# greetd) and Plymouth.
chroot "$MOUNTPOINT" env DEBIAN_FRONTEND=noninteractive apt-get install -y \
    linux-image-amd64 \
    amd64-microcode \
    firmware-linux

# Automatic updates for everything Debian publishes,
# not only security: the package default covers the
# security suite alone, so widen the origin pattern
# to the whole Debian archive -- trixie, trixie-updates
# and trixie-security. No automatic reboot: a new
# kernel is installed and waits for a manual restart.
cat > "$MOUNTPOINT/etc/apt/apt.conf.d/52unattended-upgrades-local" <<'EOF'
Unattended-Upgrade::Origins-Pattern {
    "origin=Debian";
};
Unattended-Upgrade::Automatic-Reboot "false";
EOF

# Create the user the Debian way, with adduser, in the
# sudo group. Root stays locked: administration is
# sudo from this account.
chroot "$MOUNTPOINT" adduser --disabled-password --gecos "$FULLNAME" "$USERNAME"
echo "$USERNAME:$USER_PASSWORD" | chroot "$MOUNTPOINT" chpasswd
chroot "$MOUNTPOINT" adduser "$USERNAME" sudo
chroot "$MOUNTPOINT" passwd -l root

# Periodic Btrfs scrub, the Debian way: the
# btrfsmaintenance package, not the btrfs-scrub@
# template units from Arch, which Debian does not
# ship. Point it at the root filesystem.
sed -i 's|^BTRFS_SCRUB_MOUNTPOINTS=.*|BTRFS_SCRUB_MOUNTPOINTS="/"|' "$MOUNTPOINT/etc/default/btrfsmaintenance"

# systemd services
SYSTEMD_SERVICES=(
    btrfs-scrub.timer
    systemd-timesyncd.service
    NetworkManager.service
    systemd-boot-update.service
)

systemctl --root="$MOUNTPOINT" enable "${SYSTEMD_SERVICES[@]}"

# Remove the "Linux Boot Manager" EFI entry. The
# package's first install creates it pointing straight
# at systemd-boot, which Secure Boot refuses; the
# entry that boots is "Debian", pointing at the shim.
# Deleting it once is enough: the update service
# already runs bootctl with --no-variables, so it
# does not come back at boot. A package update may
# recreate it; deleting it again is one command.
for ENTRY in $(chroot "$MOUNTPOINT" efibootmgr | awk '/Linux Boot Manager/ { print substr($1, 5, 4) }'); do
    chroot "$MOUNTPOINT" efibootmgr -q -b "$ENTRY" -B
done

# Show what the bootloader install actually produced,
# before unmounting. On the first VM run of this draft,
# this output is the checklist: shim and systemd-boot
# binaries on the ESP, a loader entry for the kernel,
# and the kernel and initrd copies beside it.
chroot "$MOUNTPOINT" bootctl status || true
ls -R "$MOUNTPOINT/boot/EFI" "$MOUNTPOINT/boot/loader" || true
cat "$MOUNTPOINT/boot/loader/loader.conf" || true

# Same for timezone, locales and keyboard.
chroot "$MOUNTPOINT" readlink /etc/localtime || true
chroot "$MOUNTPOINT" locale -a || true
cat "$MOUNTPOINT/etc/default/locale" "$MOUNTPOINT/etc/default/keyboard" || true

# Unmount everything and close the LUKS device
umount -R "$MOUNTPOINT"

# Closing can find the device busy for a while after
# the unmount, with nothing mounted and no process
# holding it. Give it a few seconds, then defer the
# close to whenever the last reference drops instead
# of failing a finished install.
sync
udevadm settle
for attempt in 1 2 3 4 5; do
    cryptsetup close "$LUKS_NAME" && break
    sleep 2
done
cryptsetup status "$LUKS_NAME" >/dev/null 2>&1 && cryptsetup close --deferred "$LUKS_NAME"

exit 0
