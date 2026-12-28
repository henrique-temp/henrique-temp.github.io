#!/usr/bin/env bash

# Install Ubuntu 26.04 LTS (dual-boot with Windows, LUKS + TPM 2.0):
# partition the disk, set up LUKS and Btrfs, bootstrap with
# mmdebstrap, enroll the TPM and install GRUB.
#
# Run in the Ubuntu 26.04 LiveCD ("Try Ubuntu"), from the
# folder holding system.conf and disk.conf, after editing
# those files. The disk named in disk.conf is erased
# without asking.
#
# Secure Boot stays on, with the factory keys: shim, GRUB
# and the kernel are signed by Canonical, so there is
# nothing to enroll and no Setup Mode. The TPM 2.0 must be
# enabled in the firmware.

# Set protections for the following script
set -euo pipefail

# The LiveCD user is not root, so the script re-runs itself
# with sudo. No sudo needed in front of it.
if [[ "$EUID" != "0" ]]; then
    exec sudo "$0" "$@"
fi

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
    -n "$UBUNTU_RELEASE" &&
    -n "$LOCALE" &&
    -n "$TIMEZONE" &&
    -n "$KEYBOARD_LAYOUT" &&
    -n "$KEYBOARD_VARIANT" &&
    -n "$DISK"
]] || exit 1

# UEFI
if [[ "$(cat /sys/firmware/efi/fw_platform_size 2>/dev/null)" != "64" ]]; then
    exit 1
fi

# Ping
if ! ping -c 4 br.archive.ubuntu.com >/dev/null 2>&1; then
    exit 1
fi

# Sync the clock. A wrong clock breaks package signatures.
timedatectl set-ntp true

export DEBIAN_FRONTEND=noninteractive

# Tools the LiveCD needs for this script
apt-get update
apt-get install -y mmdebstrap gdisk dosfstools btrfs-progs cryptsetup ntfs-3g tpm2-tools systemd-cryptsetup

# Partitioning
# Show the disk that is about to be erased.
lsblk -d -o NAME,MODEL,SIZE "$DISK"

# Calculate the disk size.
DISK_MIB=$(( $(blockdev --getsize64 "$DISK") / 1024 / 1024 ))
HALF_MIB=$(( (DISK_MIB - 1024 - 2048 - 16 - 1024 - 2) / 2 ))

# Then create the partitions for Windows and Ubuntu.
# The Ubuntu side is the layout the Ubuntu installer uses
# with encryption: the ESP, an unencrypted ext4 /boot and
# the LUKS root. GRUB never opens the LUKS volume, so the
# passphrase slot keeps the Argon2id default and the TPM
# unlocks the disk later, in the initramfs.
sgdisk -o \
       -n1:0:+1G -t1:EF00 \
       -n2:0:+2G -t2:8300 \
       -n3:0:+"${HALF_MIB}"M -t3:8309 \
       -n4:0:+16M -t4:0C01 \
       -n5:0:+"${HALF_MIB}"M -t5:0700 \
       -n6:0:+1G -t6:2700 \
       -A 6:set:0 \
       -A 6:set:63 \
       -p "$DISK"

ESP="${DISK}1"
BOOT="${DISK}2"
ROOT="${DISK}3"

WINDOWS="${DISK}5"
RECOVERY="${DISK}6"

partprobe "$DISK"
udevadm settle

# Cryptsetup
LUKS_NAME="cryptroot"

echo -n "$LUKS_PASSWORD" | cryptsetup -q luksFormat --type luks2 -d - --sector-size 4096 "$ROOT"
echo -n "$LUKS_PASSWORD" | cryptsetup -q open -d - --allow-discards --persistent "$ROOT" "$LUKS_NAME"

LUKS_DEVICE="/dev/mapper/${LUKS_NAME}"
LUKS_UUID=$(cryptsetup luksUUID "$ROOT")

# Formatting
mkfs.fat -F 32 "$ESP"
mkfs.ext4 "$BOOT"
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

# Mount the subvolumes
BTRFS_OPTIONS="noatime,compress=zstd:5"

for ITEM in "${BTRFS_SUBVOLUMES[@]}"; do
    mount -m -o "$BTRFS_OPTIONS",subvol="${ITEM%%:*}" "$LUKS_DEVICE" "${MOUNTPOINT}${ITEM#*:}"
done

# The ext4 /boot, and the ESP inside it
mount -m "$BOOT" "${MOUNTPOINT}/boot"
mount -m -o umask=0077 "$ESP" "${MOUNTPOINT}/boot/efi"

# Bootstrap the base system. This is the pacstrap of the
# Ubuntu world: mmdebstrap lays down the minimal system,
# resolving dependencies with apt itself, and apt inside
# the chroot does the rest. The updates and security
# mirrors are here from the start, so the system is born
# patched instead of catching up afterwards.
# The keyring is named on purpose: mmdebstrap only guesses
# the Ubuntu one when distro-info-data happens to be there.
# check/empty is skipped because the subvolumes and /boot
# are already mounted under $MOUNTPOINT, and output/dev
# because systemd mounts devtmpfs over /dev at boot anyway.
mmdebstrap \
    --mode=root \
    --variant=debootstrap \
    --architectures=amd64 \
    --components="main,restricted,universe,multiverse" \
    --keyring=/usr/share/keyrings/ubuntu-archive-keyring.gpg \
    --skip=check/empty,output/dev \
    "$UBUNTU_RELEASE" \
    "$MOUNTPOINT" \
    "deb https://br.archive.ubuntu.com/ubuntu/ $UBUNTU_RELEASE main restricted universe multiverse" \
    "deb https://br.archive.ubuntu.com/ubuntu/ $UBUNTU_RELEASE-updates main restricted universe multiverse" \
    "deb https://security.ubuntu.com/ubuntu/ $UBUNTU_RELEASE-security main restricted universe multiverse"

# Package sources, in the deb822 format Ubuntu uses since
# 24.04. mmdebstrap leaves a one-line sources.list from
# the mirrors above; replace it with the full default file.
rm -f "$MOUNTPOINT/etc/apt/sources.list"
mkdir -p "$MOUNTPOINT/etc/apt/sources.list.d"
cat > "$MOUNTPOINT/etc/apt/sources.list.d/ubuntu.sources" <<EOF
Types: deb
URIs: https://br.archive.ubuntu.com/ubuntu/
Suites: $UBUNTU_RELEASE $UBUNTU_RELEASE-updates $UBUNTU_RELEASE-backports
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

Types: deb
URIs: https://security.ubuntu.com/ubuntu/
Suites: $UBUNTU_RELEASE-security
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF

# Fstab
BTRFS_UUID=$(blkid -s UUID -o value "$LUKS_DEVICE")
BOOT_UUID=$(blkid -s UUID -o value "$BOOT")
ESP_UUID=$(blkid -s UUID -o value "$ESP")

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
UUID=$BOOT_UUID                             /boot                  ext4    defaults                           0      2
UUID=$ESP_UUID                              /boot/efi              vfat    umask=0077                         0      2
EOF

# Crypttab: the initramfs opens the LUKS volume, trying the
# TPM first and falling back to the passphrase. The TPM slot
# itself is enrolled at the end of this script.
cat > "$MOUNTPOINT/etc/crypttab" <<EOF
$LUKS_NAME UUID=$LUKS_UUID none luks,discard,x-initrd.attach,tpm2-device=auto
EOF

# Make sure dracut puts the TPM unlock modules in the initramfs
mkdir -p "$MOUNTPOINT/etc/dracut.conf.d"
echo 'add_dracutmodules+=" systemd-cryptsetup tpm2-tss "' \
    > "$MOUNTPOINT/etc/dracut.conf.d/10-luks-tpm.conf"

# GRUB configuration, written before the packages so the
# first update-grub already uses it. The menu stays visible
# for five seconds, and os-prober stays on so Windows is
# found in the menu after it is installed.
cat > "$MOUNTPOINT/etc/default/grub" <<'EOF'
GRUB_DEFAULT=0
GRUB_TIMEOUT_STYLE=menu
GRUB_TIMEOUT=5
GRUB_DISTRIBUTOR=`lsb_release -i -s 2> /dev/null || echo Ubuntu`
GRUB_CMDLINE_LINUX_DEFAULT="quiet splash"
GRUB_CMDLINE_LINUX="rootflags=subvol=@"
GRUB_DISABLE_OS_PROBER=false
EOF

# Network: NetworkManager manages everything, the file the
# Ubuntu desktop installer writes. DNS goes through
# systemd-resolved, by the stub resolv.conf below.
mkdir -p "$MOUNTPOINT/etc/netplan"
cat > "$MOUNTPOINT/etc/netplan/01-network-manager-all.yaml" <<'EOF'
network:
  version: 2
  renderer: NetworkManager
EOF
chmod 600 "$MOUNTPOINT/etc/netplan/01-network-manager-all.yaml"

# Prepare the chroot: bind mounts, DNS from the LiveCD and
# a policy-rc.d so package installs do not try to start
# services inside the chroot.
mount --rbind /dev "$MOUNTPOINT/dev"
mount --rbind /proc "$MOUNTPOINT/proc"
mount --rbind /sys "$MOUNTPOINT/sys"
cp /etc/resolv.conf "$MOUNTPOINT/etc/resolv.conf"
echo "exit 101" > "$MOUNTPOINT/usr/sbin/policy-rc.d"
chmod +x "$MOUNTPOINT/usr/sbin/policy-rc.d"

# System install
SYSTEM_PACKAGES=(
    ubuntu-minimal
    linux-generic
    linux-firmware
    amd64-microcode
    shim-signed
    grub-efi-amd64-signed
    grub-efi-amd64-bin
    efibootmgr
    mokutil
    os-prober
    network-manager
    systemd-resolved
    systemd-timesyncd
    systemd-oomd
    dracut
    cryptsetup
    systemd-cryptsetup
    tpm2-tools
    btrfs-progs
    dosfstools
    sudo
    locales
    language-pack-pt
    console-setup
    keyboard-configuration
    tzdata
    vim
    nano
)

chroot "$MOUNTPOINT" apt-get update
chroot "$MOUNTPOINT" apt-get install -y "${SYSTEM_PACKAGES[@]}"

# Rebuild the initramfs with everything in place: fstab,
# crypttab and the TPM tools are only all present now.
chroot "$MOUNTPOINT" update-initramfs -u -k all

# Timezone
ln -sf "../usr/share/zoneinfo/$TIMEZONE" "$MOUNTPOINT/etc/localtime"
echo "$TIMEZONE" > "$MOUNTPOINT/etc/timezone"
chroot "$MOUNTPOINT" dpkg-reconfigure -f noninteractive tzdata
chroot "$MOUNTPOINT" hwclock --systohc

# Locale
chroot "$MOUNTPOINT" locale-gen "$LOCALE" en_US.UTF-8
chroot "$MOUNTPOINT" update-locale LANG="$LOCALE"

# Keyboard
cat > "$MOUNTPOINT/etc/default/keyboard" <<EOF
XKBMODEL="pc105"
XKBLAYOUT="$KEYBOARD_LAYOUT"
XKBVARIANT="$KEYBOARD_VARIANT"
XKBOPTIONS=""
BACKSPACE="guess"
EOF
chroot "$MOUNTPOINT" dpkg-reconfigure -f noninteractive keyboard-configuration
chroot "$MOUNTPOINT" dpkg-reconfigure -f noninteractive console-setup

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

# DNS through the systemd-resolved stub, as Ubuntu ships it
ln -sf ../run/systemd/resolve/stub-resolv.conf "$MOUNTPOINT/etc/resolv.conf"

# Machine ID
chroot "$MOUNTPOINT" systemd-machine-id-setup

# Create the user. The sudo group is the Ubuntu wheel.
useradd -R "$MOUNTPOINT" -m -s /bin/bash -G sudo,adm,cdrom,dip,plugdev -c "$FULLNAME" "$USERNAME"
echo "$USERNAME:$USER_PASSWORD" | chpasswd -R "$MOUNTPOINT"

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

# Bootloader: shim and the signed GRUB, the Canonical chain.
# The removable copy is the fallback boot path, and
# update-grub writes the menu with the kernels in /boot.
chroot "$MOUNTPOINT" grub-install \
    --target=x86_64-efi \
    --efi-directory=/boot/efi \
    --bootloader-id=ubuntu \
    --recheck
chroot "$MOUNTPOINT" grub-install \
    --target=x86_64-efi \
    --efi-directory=/boot/efi \
    --removable \
    --no-nvram \
    --recheck
chroot "$MOUNTPOINT" update-grub

test -f "$MOUNTPOINT/boot/efi/EFI/ubuntu/shimx64.efi"
test -f "$MOUNTPOINT/boot/efi/EFI/ubuntu/grubx64.efi"
test -f "$MOUNTPOINT/boot/grub/grub.cfg"

# Enroll the TPM 2.0 in the LUKS volume, from the start.
# No PIN: the TPM unlocks the disk by itself, sealed to
# PCR 7, the Secure Boot state and keys. The passphrase
# stays as the fallback, and secure-boot-tpm.sh re-enrolls
# the slot if a firmware or Secure Boot change breaks it.
systemd-cryptenroll --tpm2-device=list
echo -n "$LUKS_PASSWORD" | systemd-cryptenroll \
    --unlock-key-file=- \
    --tpm2-device=auto \
    --tpm2-pcrs=7 \
    --tpm2-with-pin=no \
    "$ROOT"
systemd-cryptenroll "$ROOT"

# systemd services
SYSTEMD_SERVICES=(
    btrfs-scrub@-.timer
    systemd-timesyncd.service
    NetworkManager.service
    systemd-resolved.service
    systemd-oomd.service
)

systemctl --root="$MOUNTPOINT" enable "${SYSTEMD_SERVICES[@]}"

# Services may start again on the installed system
rm -f "$MOUNTPOINT/usr/sbin/policy-rc.d"

# Unmount $MOUNTPOINT
umount -R "$MOUNTPOINT"

# Close $LUKS_NAME
cryptsetup close "$LUKS_NAME"

exit 0
