#!/usr/bin/env bash

# Install CachyOS: partition the disk, set up LUKS and
# Btrfs, build the UKIs and install systemd-boot.
#
# Run as root in the Arch LiveCD, from the folder holding
# system.conf and disk.conf, after editing those files.
# The disk named in disk.conf is erased without asking.

# Set protections for the following script
set -euo pipefail

# Load the variables from system.conf and disk.conf, in this folder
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
    -n "$KEYMAP" &&
    -n "$FONT" &&
    -n "$DISK"
]] || exit 1

# UEFI
if [[ "$(cat /sys/firmware/efi/fw_platform_size 2>/dev/null)" != "64" ]]; then
    exit 1
fi

# Ping
if ! ping -c 4 ping.archlinux.org >/dev/null 2>&1; then
    exit 1
fi

# Sync the clock. A wrong clock breaks package signatures.
timedatectl set-ntp true

# Pacman configuration for the LiveCD.
# pacstrap -P copies it to the installed system.
cat > /etc/pacman.conf <<'EOF'
[options]
HoldPkg = pacman glibc
Architecture = x86_64 x86_64_v3

Color
CheckSpace
VerbosePkgLists
ParallelDownloads = 20
DownloadUser = alpm

SigLevel = Required DatabaseOptional
LocalFileSigLevel = Optional

[cachyos-v3]
Include = /etc/pacman.d/cachyos-v3-mirrorlist

[cachyos-core-v3]
Include = /etc/pacman.d/cachyos-v3-mirrorlist

[cachyos-extra-v3]
Include = /etc/pacman.d/cachyos-v3-mirrorlist

[cachyos]
Include = /etc/pacman.d/cachyos-mirrorlist

[core]
Include = /etc/pacman.d/mirrorlist

[extra]
Include = /etc/pacman.d/mirrorlist

[multilib]
Include = /etc/pacman.d/mirrorlist
EOF

# Mirrorlist
cat > /etc/pacman.d/mirrorlist <<'EOF'
##
## Arch Linux Mirrorlist
## Selected by @picancodev<https://github.com/picancodev>
##

Server = https://archlinux.c3sl.ufpr.br/$repo/os/$arch
Server = https://br.mirrors.cicku.me/archlinux/$repo/os/$arch
Server = https://mirror.ufscar.br/archlinux/$repo/os/$arch
Server = https://mirrors.ic.unicamp.br/archlinux/$repo/os/$arch
Server = https://fastly.mirror.pkgbuild.com/$repo/os/$arch
Server = https://geo.mirror.pkgbuild.com/$repo/os/$arch
Server = https://ftpmirror.infania.net/mirror/archlinux/$repo/os/$arch
Server = https://mirror.rackspace.com/archlinux/$repo/os/$arch
Server = https://mirror.facebook.net/archlinux/$repo/os/$arch
EOF

# CachyOS mirrorlists. The v3 path is written out in full:
# the stock pacman in the LiveCD does not expand $arch_v3.
# The installed system gets the packaged mirrorlists instead,
# through the cachyos-mirrorlist packages below.
cat > /etc/pacman.d/cachyos-mirrorlist <<'EOF'
Server = https://mirror.cachyos.org/repo/$arch/$repo
EOF

cat > /etc/pacman.d/cachyos-v3-mirrorlist <<'EOF'
Server = https://mirror.cachyos.org/repo/x86_64_v3/$repo
EOF

# Trust the CachyOS signing key in the LiveCD, so pacstrap
# can verify the CachyOS packages. The installed system
# trusts it through the cachyos-keyring package.
pacman-key --recv-keys F3B607488DB35A47 --keyserver keyserver.ubuntu.com
pacman-key --lsign-key F3B607488DB35A47

# Partitioning
# Show the disk that is about to be erased.
lsblk -d -o NAME,MODEL,SIZE "$DISK"

# Calculate the disk size.
DISK_MIB=$(( $(blockdev --getsize64 "$DISK") / 1024 / 1024 ))
HALF_MIB=$(( (DISK_MIB - 2048 - 16 - 2) / 2 ))

# Then create the partitions for Windows and Linux
sgdisk -o \
	   -n1:0:+1G -t1:EF00 \
	   -n2:0:+"${HALF_MIB}"M -t2:8309 \
	   -n3:0:+16M -t3:0C01 \
	   -n4:0:+"${HALF_MIB}"M -t4:0700 \
	   -n5:0:+1G -t5:2700 \
	   -A 5:set:0 \
	   -A 5:set:63 \
	   -p "$DISK"

BOOT="${DISK}1"
ROOT="${DISK}2"

WINDOWS="${DISK}4"
RECOVERY="${DISK}5"

partprobe "$DISK"
udevadm settle

# Cryptsetup
LUKS_NAME="cryptroot"

echo -n "$LUKS_PASSWORD" | cryptsetup -q luksFormat -d - --sector-size 4096 "$ROOT"
echo -n "$LUKS_PASSWORD" | cryptsetup -q open -d - --allow-discards --persistent "$ROOT" "$LUKS_NAME"

LUKS_DEVICE="/dev/mapper/${LUKS_NAME}"
LUKS_UUID=$(cryptsetup luksUUID "$ROOT")

# Formatting
mkfs.fat -F 32 "$BOOT"
mkfs.btrfs "$LUKS_DEVICE"

mkfs.ntfs -f "${WINDOWS}"
mkfs.ntfs -f "${RECOVERY}"

# Create Btrfs subvolumes
MOUNTPOINT="/mnt"

mount "$LUKS_DEVICE" "$MOUNTPOINT"

BTRFS_SUBVOLUMES=(
    @:
    @home:/home
    @cache:/var/cache
    @flatpak:/var/lib/flatpak
    @machines:/var/lib/machines
    @portables:/var/lib/portables
    @log:/var/log
    @.snapshots:/.snapshots
)

for ITEM in "${BTRFS_SUBVOLUMES[@]}"; do
    btrfs subvolume create "$MOUNTPOINT/${ITEM%%:*}"
done

umount "$MOUNTPOINT"

# Mount the subvolumes and the ESP
BTRFS_OPTIONS="noatime,compress=zstd:5"

for ITEM in "${BTRFS_SUBVOLUMES[@]}"; do
    mount -m -o "$BTRFS_OPTIONS",subvol="${ITEM%%:*}" "$LUKS_DEVICE" "${MOUNTPOINT}${ITEM#*:}"
done

mount -m -o umask=0077 "$BOOT" "${MOUNTPOINT}/boot"

# Preparing the system
mkdir -p "$MOUNTPOINT/etc/mkinitcpio.conf.d"
mkdir -p "$MOUNTPOINT/etc/mkinitcpio.d"
mkdir -p "$MOUNTPOINT/etc/cmdline.d"
mkdir -p "$MOUNTPOINT/boot/EFI/Linux"

# Console
cat > "$MOUNTPOINT/etc/vconsole.conf" <<EOF
KEYMAP=${KEYMAP}
FONT=${FONT}
EOF

echo "HOOKS=(base systemd autodetect microcode modconf kms keyboard sd-vconsole block sd-encrypt filesystems fsck)" \
    > "$MOUNTPOINT/etc/mkinitcpio.conf.d/99-hooks.conf"

cat > "$MOUNTPOINT/etc/mkinitcpio.d/linux-cachyos.preset" <<EOF
ALL_kver="/boot/vmlinuz-linux-cachyos"
PRESETS=('default' 'fallback')

default_uki="/boot/EFI/Linux/cachyos.efi"

fallback_uki="/boot/EFI/Linux/cachyos-fallback.efi"
fallback_options="-S autodetect"
EOF

cat > "$MOUNTPOINT/etc/cmdline.d/00-root.conf" <<EOF
rd.luks.name=$LUKS_UUID=$LUKS_NAME root=$LUKS_DEVICE rootflags=subvol=@ rw
EOF

# System install
SYSTEM_PACKAGES=(
    base
    linux-cachyos
    linux-cachyos-headers
    linux-firmware
    cachyos-keyring
    cachyos-mirrorlist
    cachyos-v3-mirrorlist
    cachyos-settings
    sudo
    systemd-ukify
    networkmanager
    cryptsetup
    btrfs-progs
    dosfstools
    amd-ucode
    vim
    nano
)

pacstrap -KP "$MOUNTPOINT" "${SYSTEM_PACKAGES[@]}"

test -f "$MOUNTPOINT/boot/EFI/Linux/cachyos.efi"
test -f "$MOUNTPOINT/boot/EFI/Linux/cachyos-fallback.efi"

# Fstab
BTRFS_UUID=$(blkid -s UUID -o value "$LUKS_DEVICE")
BOOT_UUID=$(blkid -s UUID -o value "$BOOT")

# The extra spaces keep the columns aligned
cat > "$MOUNTPOINT/etc/fstab" <<EOF
# <file system>                            <dir>                  <type>  <options>                          <dump> <pass>
UUID=$BTRFS_UUID  /                      btrfs   $BTRFS_OPTIONS,subvol=@            0      0
UUID=$BTRFS_UUID  /home                  btrfs   $BTRFS_OPTIONS,subvol=@home        0      0
UUID=$BTRFS_UUID  /var/cache             btrfs   $BTRFS_OPTIONS,subvol=@cache       0      0
UUID=$BTRFS_UUID  /var/lib/flatpak       btrfs   $BTRFS_OPTIONS,subvol=@flatpak     0      0
UUID=$BTRFS_UUID  /var/lib/machines      btrfs   $BTRFS_OPTIONS,subvol=@machines    0      0
UUID=$BTRFS_UUID  /var/lib/portables     btrfs   $BTRFS_OPTIONS,subvol=@portables   0      0
UUID=$BTRFS_UUID  /var/log               btrfs   $BTRFS_OPTIONS,subvol=@log         0      0
UUID=$BTRFS_UUID  /.snapshots            btrfs   $BTRFS_OPTIONS,subvol=@.snapshots  0      0
UUID=$BOOT_UUID                             /boot                  vfat    umask=0077                         0      2
EOF

# Timezone
ln -sf "../usr/share/zoneinfo/$TIMEZONE" "$MOUNTPOINT/etc/localtime"
arch-chroot "$MOUNTPOINT" hwclock --systohc

# Locale-gen
cat > "$MOUNTPOINT/etc/locale.gen" <<EOF
${LOCALE} UTF-8
en_US.UTF-8 UTF-8
EOF

arch-chroot "$MOUNTPOINT" locale-gen

echo "LANG=${LOCALE}" > "$MOUNTPOINT/etc/locale.conf"

# Set the hostname and the hosts file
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

# Network
mkdir -p "$MOUNTPOINT/etc/NetworkManager/conf.d"

cat > "$MOUNTPOINT/etc/NetworkManager/conf.d/dns.conf" <<'EOF'
[main]
dns=systemd-resolved
EOF

ln -sf /run/systemd/resolve/stub-resolv.conf "$MOUNTPOINT/etc/resolv.conf"

# Create the user
useradd -R "$MOUNTPOINT" -m -G wheel -c "$FULLNAME" "$USERNAME"
echo "$USERNAME:$USER_PASSWORD" | chpasswd -R "$MOUNTPOINT"

# Sudo
echo "%wheel ALL=(ALL:ALL) ALL" > "$MOUNTPOINT/etc/sudoers.d/00-wheel"
chmod 440 "$MOUNTPOINT/etc/sudoers.d/00-wheel"
visudo -cf "$MOUNTPOINT/etc/sudoers.d/00-wheel"

# Emergency without root password
mkdir -p "$MOUNTPOINT/etc/systemd/system/emergency.service.d"

cat > "$MOUNTPOINT/etc/systemd/system/emergency.service.d/override.conf" <<EOF
[Service]
Environment=SYSTEMD_SULOGIN_FORCE=1
EOF

# Rescue without root password
mkdir -p "$MOUNTPOINT/etc/systemd/system/rescue.service.d"

cat > "$MOUNTPOINT/etc/systemd/system/rescue.service.d/override.conf" <<EOF
[Service]
Environment=SYSTEMD_SULOGIN_FORCE=1
EOF

# Lock the root password
passwd -R "$MOUNTPOINT" -l root

# Bootloader
bootctl --root="$MOUNTPOINT" --variables=yes install

cat > "$MOUNTPOINT/boot/loader/loader.conf" <<EOF
default cachyos.efi
timeout 5
console-mode auto
editor no
EOF

# systemd services
SYSTEMD_SERVICES=(
    btrfs-scrub@-.timer
    systemd-timesyncd.service
    NetworkManager.service
    systemd-resolved.service
    systemd-oomd.service
    systemd-boot-update.service
    ananicy-cpp.service
    pci-latency.service
    cachyos-iw-set-regdomain.path
)

systemctl --root="$MOUNTPOINT" enable "${SYSTEMD_SERVICES[@]}"

# Unmount $MOUNTPOINT
umount -R "$MOUNTPOINT"

# Close $LUKS_NAME
cryptsetup close "$LUKS_NAME"

exit 0

