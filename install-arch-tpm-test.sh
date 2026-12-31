#!/usr/bin/env bash

# Install Arch Linux: partition the disk, set up Btrfs,
# build the UKIs, install systemd-boot and enroll Secure
# Boot. LUKS and dual-boot with Windows are switched on
# or off in system.conf.
#
# Run as root in the Arch LiveCD, from the folder holding
# system.conf and disk.conf, after editing those files.
# The disk named in disk.conf is erased without asking.
#
# Before running it, enable the TPM and put Secure Boot
# in Setup Mode in the firmware. After the installation,
# copy /root/secure-boot-keys.tar.gz.gpg outside the PC.
#
# TEST COPY: this one also enrolls the TPM in the LUKS
# volume during the installation, before the first reboot
# with Secure Boot active. PCR 7 may not match that boot,
# so the disk may still ask for the LUKS password. If it
# does, run secure-boot-tpm.sh after logging in.

# Set protections for the following script
set -euo pipefail

source ./system.conf
source ./disk.conf

# Check that the required variables are set and valid
[[
    -n "$FULLNAME" &&
    -n "$USERNAME" &&
    -n "$USER_PASSWORD" &&
    -n "$HOSTNAME" &&
    -n "$LOCALE" &&
    -n "$TIMEZONE" &&
    -n "$KEYMAP" &&
    -n "$FONT" &&
    -n "$DISK"
]] || exit 1

[[ "$LUKS" == "true" || "$LUKS" == "false" ]] || exit 1
[[ "$DUAL_BOOT" == "true" || "$DUAL_BOOT" == "false" ]] || exit 1

if [[ "$LUKS" == "true" ]]; then
    [[ -n "$LUKS_PASSWORD" ]] || exit 1
fi

# The snapshot-entries package must sit beside this script:
# Snapper and the boot entries are part of the installation,
# not a later setup step.
test -f ./snapshot-entries-0.5.4.tar.gz
test -f ./esp-backup-0.2.0.tar.gz
test -f ./arch-update-0.3.2.tar.gz
test -f ./arch-doctor-0.2.1.tar.gz
test -f ./snapshot-space-0.1.0.tar.gz

# UEFI
if [[ "$(cat /sys/firmware/efi/fw_platform_size 2>/dev/null)" != "64" ]]; then
    exit 1
fi

# Secure Boot is enrolled during the installation, so the
# firmware must already be in Setup Mode. Check before
# anything is erased.
SETUP_MODE=$(od -An -tu1 -j 4 -N 1 \
    /sys/firmware/efi/efivars/SetupMode-8be4df61-93ca-11d2-aa0d-00e098032b8c \
    2>/dev/null || true)

if [[ "$SETUP_MODE" != *"1"* ]]; then
    exit 1
fi

# The TPM must already be enabled in the firmware
test -e /dev/tpmrm0 || test -e /dev/tpm0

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
Architecture = auto

Color
CheckSpace
VerbosePkgLists
ParallelDownloads = 20
DownloadUser = alpm

SigLevel = Required DatabaseOptional
LocalFileSigLevel = Optional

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

# Partitioning
# Show the disk that is about to be erased.
lsblk -d -o NAME,MODEL,SIZE "$DISK"

BOOT="${DISK}1"
ROOT="${DISK}2"

# The root partition type says whether it holds LUKS
ROOT_TYPE="8300"

if [[ "$LUKS" == "true" ]]; then
    ROOT_TYPE="8309"
fi

if [[ "$DUAL_BOOT" == "true" ]]; then
    # Calculate the disk size.
    DISK_MIB=$(( $(blockdev --getsize64 "$DISK") / 1024 / 1024 ))
    HALF_MIB=$(( (DISK_MIB - 2048 - 16 - 2) / 2 ))

    # Then create the partitions for Windows and Linux
    sgdisk -o \
           -n1:0:+1G -t1:EF00 \
           -n2:0:+"${HALF_MIB}"M -t2:"$ROOT_TYPE" \
           -n3:0:+16M -t3:0C01 \
           -n4:0:+"${HALF_MIB}"M -t4:0700 \
           -n5:0:+1G -t5:2700 \
           -A 5:set:0 \
           -A 5:set:63 \
           -p "$DISK"

    WINDOWS="${DISK}4"
    RECOVERY="${DISK}5"
else
    # Calculate the $ROOT partition size
    ROOT_MIB=$(( $(blockdev --getsize64 "$DISK") / 1024 / 1024 - 1024 - 2 ))

    # Create only two partitions
    sgdisk -o \
           -n1:0:+1G -t1:EF00 \
           -n2:0:+"${ROOT_MIB}"M -t2:"$ROOT_TYPE" \
           -p "$DISK"
fi

partprobe "$DISK"
udevadm settle

ROOT_DEVICE="$ROOT"

if [[ "$LUKS" == "true" ]]; then
    # Cryptsetup
    LUKS_NAME="cryptroot"

    echo -n "$LUKS_PASSWORD" | cryptsetup -q luksFormat -d - --sector-size 4096 "$ROOT"
    echo -n "$LUKS_PASSWORD" | cryptsetup -q open -d - --allow-discards --persistent "$ROOT" "$LUKS_NAME"

    ROOT_DEVICE="/dev/mapper/${LUKS_NAME}"
    LUKS_UUID=$(cryptsetup luksUUID "$ROOT")
fi

# Formatting
mkfs.fat -F 32 "$BOOT"
mkfs.btrfs "$ROOT_DEVICE"

if [[ "$DUAL_BOOT" == "true" ]]; then
    mkfs.ntfs -f "${WINDOWS}"
    mkfs.ntfs -f "${RECOVERY}"
fi

# Create Btrfs subvolumes
MOUNTPOINT="/mnt"

mount "$ROOT_DEVICE" "$MOUNTPOINT"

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
    mount -m -o "$BTRFS_OPTIONS",subvol="${ITEM%%:*}" "$ROOT_DEVICE" "${MOUNTPOINT}${ITEM#*:}"
done

mount -m -o umask=0077 "$BOOT" "${MOUNTPOINT}/boot"

# Preparing the system
mkdir -p "$MOUNTPOINT/etc/mkinitcpio.conf.d"
mkdir -p "$MOUNTPOINT/etc/mkinitcpio.d"
mkdir -p "$MOUNTPOINT/etc/cmdline.d"
mkdir -p "$MOUNTPOINT/boot/EFI/arch"

# Console
cat > "$MOUNTPOINT/etc/vconsole.conf" <<EOF
KEYMAP=${KEYMAP}
FONT=${FONT}
EOF

if [[ "$LUKS" == "true" ]]; then
    echo "HOOKS=(base systemd autodetect microcode modconf kms keyboard sd-vconsole block sd-encrypt filesystems fsck)" \
        > "$MOUNTPOINT/etc/mkinitcpio.conf.d/99-hooks.conf"
else
    echo "HOOKS=(base systemd autodetect microcode modconf kms keyboard sd-vconsole block filesystems fsck)" \
        > "$MOUNTPOINT/etc/mkinitcpio.conf.d/99-hooks.conf"
fi

cat > "$MOUNTPOINT/etc/mkinitcpio.d/linux.preset" <<EOF
ALL_kver="/boot/vmlinuz-linux"
PRESETS=('default' 'fallback')

default_uki="/boot/EFI/arch/default.efi"

fallback_uki="/boot/EFI/arch/fallback.efi"
fallback_options="-S autodetect"
EOF

BTRFS_UUID=$(blkid -s UUID -o value "$ROOT_DEVICE")

if [[ "$LUKS" == "true" ]]; then
    cat > "$MOUNTPOINT/etc/cmdline.d/00-root.conf" <<EOF
rd.luks.name=$LUKS_UUID=$LUKS_NAME root=$ROOT_DEVICE rootflags=subvol=@ rw
EOF
else
    cat > "$MOUNTPOINT/etc/cmdline.d/00-root.conf" <<EOF
root=UUID=$BTRFS_UUID rootflags=subvol=@ rw
EOF
fi

# System install
SYSTEM_PACKAGES=(
    base
    linux
    linux-firmware
    sudo
    systemd-ukify
    networkmanager
    sbctl
    efitools
    tpm2-tss
    gnupg
    btrfs-progs
    snapper
    snap-pac
    dosfstools
    amd-ucode
    vim
    nano
)

if [[ "$LUKS" == "true" ]]; then
    SYSTEM_PACKAGES+=(cryptsetup)
fi

pacstrap -KP "$MOUNTPOINT" "${SYSTEM_PACKAGES[@]}"

test -f "$MOUNTPOINT/boot/EFI/arch/default.efi"
test -f "$MOUNTPOINT/boot/EFI/arch/fallback.efi"

# Fstab
BOOT_UUID=$(blkid -s UUID -o value "$BOOT")

cat > "$MOUNTPOINT/etc/fstab" <<EOF
UUID=$BTRFS_UUID / btrfs $BTRFS_OPTIONS,subvol=@ 0 0
UUID=$BTRFS_UUID /home btrfs $BTRFS_OPTIONS,subvol=@home 0 0
UUID=$BTRFS_UUID /var/cache btrfs $BTRFS_OPTIONS,subvol=@cache 0 0
UUID=$BTRFS_UUID /var/lib/flatpak btrfs $BTRFS_OPTIONS,subvol=@flatpak 0 0
UUID=$BTRFS_UUID /var/lib/machines btrfs $BTRFS_OPTIONS,subvol=@machines 0 0
UUID=$BTRFS_UUID /var/lib/portables btrfs $BTRFS_OPTIONS,subvol=@portables 0 0
UUID=$BTRFS_UUID /var/log btrfs $BTRFS_OPTIONS,subvol=@log 0 0
UUID=$BTRFS_UUID /.snapshots btrfs $BTRFS_OPTIONS,subvol=@.snapshots 0 0
UUID=$BOOT_UUID /boot vfat umask=0077 0 2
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
default arch.conf
timeout 5
console-mode auto
editor no
EOF

# Main boot entries. The UKIs live outside /EFI/Linux, so
# nothing is auto-discovered: the menu is only what these
# entries and the snapshot entries declare.
mkdir -p "$MOUNTPOINT/boot/loader/entries"

cat > "$MOUNTPOINT/boot/loader/entries/arch.conf" <<EOF
title    Arch Linux
sort-key arch-00
uki      /EFI/arch/default.efi
EOF

cat > "$MOUNTPOINT/boot/loader/entries/arch-fallback.conf" <<EOF
title    Arch Linux
version  Fallback
sort-key arch-01
uki      /EFI/arch/fallback.efi
EOF

# systemd services
SYSTEMD_SERVICES=(
    btrfs-scrub@-.timer
    systemd-timesyncd.service
    NetworkManager.service
    systemd-resolved.service
    systemd-oomd.service
    systemd-boot-update.service
    snapper-timeline.timer
    snapper-cleanup.timer
)

# Snapper configuration. The @.snapshots subvolume is already
# mounted on /.snapshots, and snapper refuses to create its
# config over an existing mount, so unmount it, let snapper
# create the config, delete the .snapshots subvolume snapper
# made, and mount @.snapshots back.
umount "$MOUNTPOINT/.snapshots"
rm -r "$MOUNTPOINT/.snapshots"
arch-chroot "$MOUNTPOINT" snapper --no-dbus -c root create-config /
btrfs subvolume delete "$MOUNTPOINT/.snapshots"
mkdir "$MOUNTPOINT/.snapshots"
mount -o "$BTRFS_OPTIONS,subvol=@.snapshots" "$ROOT_DEVICE" "$MOUNTPOINT/.snapshots"
chmod 750 "$MOUNTPOINT/.snapshots"

# snapshot-entries, from the package beside this script.
# No heredocs: the package is the program, its manpage, its
# config and its units, unpacked into the installed system.
tar -xzf ./snapshot-entries-0.5.4.tar.gz -C "$MOUNTPOINT/tmp"
install -Dm755 "$MOUNTPOINT/tmp/snapshot-entries/snapshot-entries" \
    "$MOUNTPOINT/usr/local/bin/snapshot-entries"
install -Dm644 "$MOUNTPOINT/tmp/snapshot-entries/snapshot-entries.1" \
    "$MOUNTPOINT/usr/local/share/man/man1/snapshot-entries.1"
install -Dm644 "$MOUNTPOINT/tmp/snapshot-entries/snapshot-entries.conf" \
    "$MOUNTPOINT/etc/snapshot-entries.conf"
install -Dm644 "$MOUNTPOINT/tmp/snapshot-entries/snapshot-entries.service" \
    "$MOUNTPOINT/etc/systemd/system/snapshot-entries.service"
install -Dm644 "$MOUNTPOINT/tmp/snapshot-entries/snapshot-entries.path" \
    "$MOUNTPOINT/etc/systemd/system/snapshot-entries.path"
rm -r "$MOUNTPOINT/tmp/snapshot-entries"

# esp-backup and arch-update, from their packages beside
# this script: ESP copy/restore, and pacman -Syu with a
# pinned snapshot and a checked next boot.
tar -xzf ./esp-backup-0.2.0.tar.gz -C "$MOUNTPOINT/tmp"
install -Dm755 "$MOUNTPOINT/tmp/esp-backup/esp-backup" \
    "$MOUNTPOINT/usr/local/bin/esp-backup"
install -Dm644 "$MOUNTPOINT/tmp/esp-backup/esp-backup.1" \
    "$MOUNTPOINT/usr/local/share/man/man1/esp-backup.1"
rm -r "$MOUNTPOINT/tmp/esp-backup"

tar -xzf ./arch-update-0.3.2.tar.gz -C "$MOUNTPOINT/tmp"
install -Dm755 "$MOUNTPOINT/tmp/arch-update/arch-update" \
    "$MOUNTPOINT/usr/local/bin/arch-update"
install -Dm644 "$MOUNTPOINT/tmp/arch-update/arch-update.1" \
    "$MOUNTPOINT/usr/local/share/man/man1/arch-update.1"
install -Dm644 "$MOUNTPOINT/tmp/arch-update/arch-update-check.service" \
    "$MOUNTPOINT/etc/systemd/system/arch-update-check.service"
rm -r "$MOUNTPOINT/tmp/arch-update"

# arch-doctor, from its package beside this script: one
# screen of system health.
tar -xzf ./arch-doctor-0.2.1.tar.gz -C "$MOUNTPOINT/tmp"
install -Dm755 "$MOUNTPOINT/tmp/arch-doctor/arch-doctor" \
    "$MOUNTPOINT/usr/local/bin/arch-doctor"
install -Dm644 "$MOUNTPOINT/tmp/arch-doctor/arch-doctor.1" \
    "$MOUNTPOINT/usr/local/share/man/man1/arch-doctor.1"
rm -r "$MOUNTPOINT/tmp/arch-doctor"

# snapshot-space, from its package beside this script:
# what the snapshots hold, pinned state included.
tar -xzf ./snapshot-space-0.1.0.tar.gz -C "$MOUNTPOINT/tmp"
install -Dm755 "$MOUNTPOINT/tmp/snapshot-space/snapshot-space" \
    "$MOUNTPOINT/usr/local/bin/snapshot-space"
install -Dm644 "$MOUNTPOINT/tmp/snapshot-space/snapshot-space.1" \
    "$MOUNTPOINT/usr/local/share/man/man1/snapshot-space.1"
rm -r "$MOUNTPOINT/tmp/snapshot-space"

# Every service enabled in one place, now that the
# utilities' units exist too.
systemctl --root="$MOUNTPOINT" enable \
    "${SYSTEMD_SERVICES[@]}" \
    snapshot-entries.path \
    snapshot-entries.service \
    arch-update-check.service


# Secure Boot, enrolled now instead of after the first
# boot. Everything runs in the chroot, so sbctl records
# the paths of the installed system, and arch-chroot
# gives it the EFI variables of this same firmware.
arch-chroot "$MOUNTPOINT" systemd-cryptenroll --tpm2-device=list

# Back up the current Secure Boot variables once
mkdir -p "$MOUNTPOINT/root/secure-boot-backup"
arch-chroot "$MOUNTPOINT" efi-readvar -v PK -o /root/secure-boot-backup/old_PK.esl || true
arch-chroot "$MOUNTPOINT" efi-readvar -v KEK -o /root/secure-boot-backup/old_KEK.esl || true
arch-chroot "$MOUNTPOINT" efi-readvar -v db -o /root/secure-boot-backup/old_db.esl || true
arch-chroot "$MOUNTPOINT" efi-readvar -v dbx -o /root/secure-boot-backup/old_dbx.esl || true

# Create the Secure Boot keys
arch-chroot "$MOUNTPOINT" sbctl create-keys

# Create the PCR signing key
arch-chroot "$MOUNTPOINT" ukify genkey \
    --pcr-private-key=/etc/systemd/tpm2-pcr-private-key-initrd.pem \
    --pcr-public-key=/etc/systemd/tpm2-pcr-public-key-initrd.pem

chmod 600 "$MOUNTPOINT/etc/systemd/tpm2-pcr-private-key-initrd.pem"

# ukify signs the PCR 11 policy inside each UKI.
# sbctl signs the UKI itself for Secure Boot.
mkdir -p "$MOUNTPOINT/etc/kernel"

cat > "$MOUNTPOINT/etc/kernel/uki.conf" <<'EOF'
[UKI]
SignInitrdPCRs=yes

[PCRSignature:initrd]
Phases=enter-initrd
PCRPrivateKey=/etc/systemd/tpm2-pcr-private-key-initrd.pem
PCRPublicKey=/etc/systemd/tpm2-pcr-public-key-initrd.pem
EOF

# Rebuild the UKIs with the PCR signature
arch-chroot "$MOUNTPOINT" mkinitcpio -P

# Sign the systemd-boot copy used by bootctl.
# bootctl copies the .signed file to the ESP.
arch-chroot "$MOUNTPOINT" sbctl sign -s \
    -o /usr/lib/systemd/boot/efi/systemd-bootx64.efi.signed \
    /usr/lib/systemd/boot/efi/systemd-bootx64.efi

# Install the signed systemd-boot on the ESP
arch-chroot "$MOUNTPOINT" bootctl install

# Sign the other boot manager copies on the ESP
arch-chroot "$MOUNTPOINT" sbctl sign /boot/EFI/BOOT/BOOTX64.EFI

if test -f "$MOUNTPOINT/boot/EFI/systemd/systemd-boot-fallbackx64.efi"; then
    arch-chroot "$MOUNTPOINT" sbctl sign /boot/EFI/systemd/systemd-boot-fallbackx64.efi
fi

# Sign the UKIs and save them for future updates
arch-chroot "$MOUNTPOINT" sbctl sign -s /boot/EFI/arch/default.efi
arch-chroot "$MOUNTPOINT" sbctl sign -s /boot/EFI/arch/fallback.efi

# The linux package also leaves the bare kernel on the ESP.
# It is not in the boot path, but sign and save it so
# sbctl verify stays clean and updates re-sign it.
arch-chroot "$MOUNTPOINT" sbctl sign -s /boot/vmlinuz-linux

# Sign the snapshot addons that already exist
arch-chroot "$MOUNTPOINT" snapshot-entries

# Check the result
arch-chroot "$MOUNTPOINT" sbctl verify
arch-chroot "$MOUNTPOINT" bootctl status

# Back up the keys in one encrypted file.
# Copy the file outside the PC after the installation.
# Save the backup password outside the PC too.
test -d "$MOUNTPOINT/var/lib/sbctl"
test -f "$MOUNTPOINT/etc/systemd/tpm2-pcr-private-key-initrd.pem"
test -f "$MOUNTPOINT/etc/systemd/tpm2-pcr-public-key-initrd.pem"
test -f "$MOUNTPOINT/etc/kernel/uki.conf"
test -d "$MOUNTPOINT/root/secure-boot-backup"

arch-chroot "$MOUNTPOINT" tar -czf - \
    /var/lib/sbctl \
    /etc/systemd/tpm2-pcr-private-key-initrd.pem \
    /etc/systemd/tpm2-pcr-public-key-initrd.pem \
    /etc/kernel/uki.conf \
    /root/secure-boot-backup \
    | arch-chroot "$MOUNTPOINT" gpg --pinentry-mode loopback -c --cipher-algo AES256 \
    > "$MOUNTPOINT/root/secure-boot-keys.tar.gz.gpg"

chmod 600 "$MOUNTPOINT/root/secure-boot-keys.tar.gz.gpg"

# Check that the backup can be opened
arch-chroot "$MOUNTPOINT" gpg --pinentry-mode loopback -d /root/secure-boot-keys.tar.gz.gpg \
    | arch-chroot "$MOUNTPOINT" tar -tzf -

# Enroll the keys in the firmware
arch-chroot "$MOUNTPOINT" sbctl status || true

# Enroll my keys and the Microsoft keys.
# Microsoft keys keep Windows and the GPU option ROM working.
arch-chroot "$MOUNTPOINT" sbctl enroll-keys -i -m

# Sign everything again and check the result
arch-chroot "$MOUNTPOINT" sbctl sign-all
arch-chroot "$MOUNTPOINT" sbctl verify
arch-chroot "$MOUNTPOINT" sbctl list-enrolled-keys
arch-chroot "$MOUNTPOINT" bootctl status

# TEST: enroll the TPM now, still in the LiveCD boot.
# PCR 7 checks the Secure Boot state and keys.
# The signed PCR 11 policy checks the UKI.
# The initrd policy reference only allows unlocking in
# the initrd. No PIN: the TPM unlocks by itself.
if [[ "$LUKS" == "true" ]]; then
    # systemd-cryptenroll ignores a piped passphrase and
    # asks through the ask-password agent instead, so hand
    # it the password as a key file and delete it either way.
    echo -n "$LUKS_PASSWORD" > "$MOUNTPOINT/root/luks-password"
    chmod 600 "$MOUNTPOINT/root/luks-password"

    if arch-chroot "$MOUNTPOINT" systemd-cryptenroll \
        --unlock-key-file=/root/luks-password \
        --wipe-slot=tpm2 \
        --tpm2-device=auto \
        --tpm2-pcrs=7 \
        --tpm2-public-key=/etc/systemd/tpm2-pcr-public-key-initrd.pem \
        --tpm2-public-key-pcrs=11 \
        --tpm2-public-key-policyref=initrd \
        --tpm2-with-pin=no \
        "$ROOT"; then
        rm "$MOUNTPOINT/root/luks-password"
    else
        rm "$MOUNTPOINT/root/luks-password"
        exit 1
    fi

    arch-chroot "$MOUNTPOINT" systemd-cryptenroll "$ROOT"
fi

# Snapshot 1: the exact state of the system as installed,
# made and pinned by the programs themselves, so the format
# lives in one place. Pinning also reconciles the boot
# entries, so the first menu already shows it.
arch-chroot "$MOUNTPOINT" snapper --no-dbus -c root create \
    --description "Fresh install"
arch-chroot "$MOUNTPOINT" snapshot-entries pin 1 "Fresh install"

# Unmount $MOUNTPOINT
umount -R "$MOUNTPOINT"

if [[ "$LUKS" == "true" ]]; then
    # The mapper can stay busy for a moment after unmounting
    # while udev still holds it. Settle, then fall back to a
    # deferred close instead of failing a finished install.
    sync
    udevadm settle
    cryptsetup close "$LUKS_NAME" || cryptsetup close --deferred "$LUKS_NAME"
fi

exit 0

