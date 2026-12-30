#!/usr/bin/env bash

# Install Debian 13 "trixie": LUKS2 + Btrfs, mmdebstrap
# bootstrap, systemd-boot with Debian's signed shim.
# Tested in a VirtualBox VM (UEFI, Secure Boot,
# dual-boot) on 2026-12-30. Not yet run on a real disk.
#
# Run as root in a Debian live system booted in UEFI
# mode, from the folder holding system.conf and
# disk.conf. The disk named in disk.conf is erased
# without asking.
#
# If it stops in the middle, undo by hand:
#   umount -R /mnt
#   cryptsetup close cryptroot

# Set protections for the following script
set -euo pipefail

# The live locale does not exist in the target yet;
# C.UTF-8 always does and keeps perl quiet.
export LANG=C.UTF-8 LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive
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

[[ "$(id -u)" == "0" ]] || exit 1
[[ "$(cat /sys/firmware/efi/fw_platform_size 2>/dev/null)" == "64" ]] || exit 1
ping -c 4 deb.debian.org >/dev/null 2>&1 || exit 1

# Tools on the live system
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

# Drop the live medium as an apt source: it only makes
# apt complain about its Version value.
grep -rl '/run/live/medium' /etc/apt/sources.list /etc/apt/sources.list.d 2>/dev/null | xargs -r sed -i '\|/run/live/medium|d'

apt-get update
apt-get install -y "${LIVE_PACKAGES[@]}"

# Sync the clock (wrong clock breaks signatures). The
# live image has no NTP service, hence timesyncd above.
timedatectl set-ntp true

# Partitioning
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

# Re-read the partition table. No partprobe in the
# live image; blockdev is there.
blockdev --rereadpt "$DISK"
udevadm settle

# LUKS2. Sector size forced to 4096: the SSD reports 512.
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

# Btrfs subvolumes (Arch layout, @ as root)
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

# Mount subvolumes and ESP (at /boot; bootctl looks there)
BTRFS_OPTIONS="noatime,compress=zstd:5"

for ITEM in "${BTRFS_SUBVOLUMES[@]}"; do
    mount -m -o "$BTRFS_OPTIONS",subvol="${ITEM%%:*}" "$LUKS_DEVICE" "${MOUNTPOINT}${ITEM#*:}"
done

mount -m -o umask=0077 "$BOOT" "$MOUNTPOINT/boot"

# Bootstrap: minbase, so the standard set installs
# after the preseeding and locales/tzdata are born
# configured -- the installer's order. debian.sources
# is the mirror definition, so the system is born
# deb822. --skip=check/empty: subvolumes and ESP are
# already mounted on the target.
mmdebstrap \
    --skip=check/empty \
    --arch=amd64 \
    --variant=minbase \
    --include=debconf-utils \
    trixie \
    "$MOUNTPOINT" \
    ./debian.sources

# Fstab by hand, no subvolid=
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

# Crypttab, in the shape the installer writes
echo "$LUKS_NAME UUID=$LUKS_UUID none luks,discard,x-initrd.attach" > "$MOUNTPOINT/etc/crypttab"

# Kernel command line before any kernel: the
# systemd-boot hooks read it for the loader entry.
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

# Borrow the live resolver for the chroot
cp --dereference /etc/resolv.conf "$MOUNTPOINT/etc/resolv.conf"

# Bind mounts for the chroot, efivars included: the
# systemd-boot package writes its EFI entry on install.
# Every chroot below runs under unshare --fork --pid,
# like arch-chroot: a PID namespace whose init exit
# kills any daemon started inside, so nothing survives
# holding the LUKS device busy at the end.
mount --bind /dev "$MOUNTPOINT/dev"
mount --bind /dev/pts "$MOUNTPOINT/dev/pts"
mount -t proc proc "$MOUNTPOINT/proc"
mount -t sysfs sysfs "$MOUNTPOINT/sys"
mount -t efivarfs efivarfs "$MOUNTPOINT/sys/firmware/efi/efivars"
mount --bind /run "$MOUNTPOINT/run"

# Packages, part one: bootloader before kernel, so the
# systemd-boot hooks copy kernel and initrd to the ESP
# and write the loader entry. No GRUB: the integration
# is a no-op while GRUB is installed.
# TODO: initramfs-tools vs dracut (TPM unlock) is open.
# apt-get update first: mmdebstrap cleans the lists.
unshare --fork --pid chroot "$MOUNTPOINT" apt-get update

# Preseed timezone, locale, keyboard (pc86, intl --
# the installer does not offer US international) and
# automatic updates, before the packages arrive.
unshare --fork --pid chroot "$MOUNTPOINT" debconf-set-selections <<EOF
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

unshare --fork --pid chroot "$MOUNTPOINT" apt-get install -y \
    '~pstandard' \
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
    console-setup \
    keyboard-configuration \
    vim \
    unattended-upgrades

# Machine id before the kernel (names the ESP entry
# directory). Only now: minbase has no systemd.
unshare --fork --pid chroot "$MOUNTPOINT" systemd-machine-id-setup

# Packages, part two: kernel, microcode, firmware.
# NVIDIA and desktop belong to a later setup script.
unshare --fork --pid chroot "$MOUNTPOINT" apt-get install -y \
    linux-image-amd64 \
    amd64-microcode \
    firmware-linux

# Automatic updates for the whole Debian archive, not
# only security. No automatic reboot.
cat > "$MOUNTPOINT/etc/apt/apt.conf.d/52unattended-upgrades-local" <<'EOF'
Unattended-Upgrade::Origins-Pattern {
    "origin=Debian";
};
Unattended-Upgrade::Automatic-Reboot "false";
EOF

# User in the sudo group; root stays locked
unshare --fork --pid chroot "$MOUNTPOINT" adduser --disabled-password --gecos "$FULLNAME" "$USERNAME"
echo "$USERNAME:$USER_PASSWORD" | unshare --fork --pid chroot "$MOUNTPOINT" chpasswd
unshare --fork --pid chroot "$MOUNTPOINT" adduser "$USERNAME" sudo
unshare --fork --pid chroot "$MOUNTPOINT" passwd -l root

# Periodic scrub via btrfsmaintenance (Debian has no
# btrfs-scrub@ template units), on the root filesystem.
sed -i 's|^BTRFS_SCRUB_MOUNTPOINTS=.*|BTRFS_SCRUB_MOUNTPOINTS="/"|' "$MOUNTPOINT/etc/default/btrfsmaintenance"

# systemd services
SYSTEMD_SERVICES=(
    btrfs-scrub.timer
    systemd-timesyncd.service
    NetworkManager.service
    systemd-boot-update.service
)

systemctl --root="$MOUNTPOINT" enable "${SYSTEMD_SERVICES[@]}"

# Remove the "Linux Boot Manager" EFI entry: it points
# straight at systemd-boot, which Secure Boot refuses.
# The entry that boots is "Debian", via the shim.
for ENTRY in $(unshare --fork --pid chroot "$MOUNTPOINT" efibootmgr | awk '/Linux Boot Manager/ { print substr($1, 5, 4) }'); do
    unshare --fork --pid chroot "$MOUNTPOINT" efibootmgr -q -b "$ENTRY" -B
done

# Final check: bootloader, timezone, locales, keyboard
unshare --fork --pid chroot "$MOUNTPOINT" bootctl status || true
ls -R "$MOUNTPOINT/boot/EFI" "$MOUNTPOINT/boot/loader" || true
cat "$MOUNTPOINT/boot/loader/loader.conf" || true

unshare --fork --pid chroot "$MOUNTPOINT" readlink /etc/localtime || true
unshare --fork --pid chroot "$MOUNTPOINT" locale -a || true
cat "$MOUNTPOINT/etc/default/locale" "$MOUNTPOINT/etc/default/keyboard" || true

# Unmount everything and close the LUKS device
umount -R "$MOUNTPOINT"
cryptsetup close "$LUKS_NAME"
