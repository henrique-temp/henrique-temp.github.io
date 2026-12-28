#!/usr/bin/env bash

# Create the Secure Boot keys, sign the boot files, back
# the keys up and enroll them in the firmware.
#
# Put the firmware in Setup Mode before installing Arch,
# and run this after setup-snapper.sh. Copy the backup
# file outside the PC when it finishes, then reboot.
# Secure Boot may already be enabled; if it is not,
# enable it in the firmware before secure-boot-tpm.sh.

# Set protections for the following script
set -euo pipefail

# Load DISK from disk.conf, in this folder
# Read the config files next to this script,
# wherever it is run from
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

source "$SCRIPT_DIR/disk.conf"
ROOT="${DISK}2"
ESP="/boot"

PCR_PRIVATE_KEY="/etc/systemd/tpm2-pcr-private-key-initrd.pem"
PCR_PUBLIC_KEY="/etc/systemd/tpm2-pcr-public-key-initrd.pem"

BACKUP_FILE="/root/secure-boot-keys.tar.gz.gpg"

# This is root work from start to finish, so the script
# re-runs itself with sudo. No sudo needed in front of
# it, like the other scripts.
if [[ "$EUID" != "0" ]]; then
    exec sudo "$0" "$@"
fi

# UEFI
if [[ "$(cat /sys/firmware/efi/fw_platform_size 2>/dev/null)" != "64" ]]; then
    exit 1
fi

# Install the tools
pacman -S --needed sbctl efitools systemd-ukify tpm2-tss gnupg

# The TPM must already be enabled in the firmware
systemd-cryptenroll --tpm2-device=list

# Back up the current Secure Boot variables once
if ! test -d /root/secure-boot-backup; then
    mkdir -p /root/secure-boot-backup
    efi-readvar -v PK -o /root/secure-boot-backup/old_PK.esl || true
    efi-readvar -v KEK -o /root/secure-boot-backup/old_KEK.esl || true
    efi-readvar -v db -o /root/secure-boot-backup/old_db.esl || true
    efi-readvar -v dbx -o /root/secure-boot-backup/old_dbx.esl || true
fi

# Create the Secure Boot keys once
if ! test -f /var/lib/sbctl/keys/db/db.key; then
    sbctl create-keys
fi

# Create the PCR signing key once
if ! test -f "$PCR_PRIVATE_KEY"; then
    ukify genkey \
        --pcr-private-key="$PCR_PRIVATE_KEY" \
        --pcr-public-key="$PCR_PUBLIC_KEY"
fi

chmod 600 "$PCR_PRIVATE_KEY"

# ukify signs the PCR 11 policy inside each UKI.
# sbctl signs the UKI itself for Secure Boot.
mkdir -p /etc/kernel
cat > /etc/kernel/uki.conf <<EOF
[UKI]
SignInitrdPCRs=yes

[PCRSignature:initrd]
Phases=enter-initrd
PCRPrivateKey=$PCR_PRIVATE_KEY
PCRPublicKey=$PCR_PUBLIC_KEY
EOF

# Rebuild the UKIs with the PCR signature
mkinitcpio -P

# Sign the systemd-boot copy used by bootctl.
# bootctl copies the .signed file to the ESP.
sbctl sign -s \
    -o /usr/lib/systemd/boot/efi/systemd-bootx64.efi.signed \
    /usr/lib/systemd/boot/efi/systemd-bootx64.efi

# Install the signed systemd-boot on the ESP
bootctl install

# Sign the other boot manager copies on the ESP
sbctl sign "$ESP/EFI/BOOT/BOOTX64.EFI"

if test -f "$ESP/EFI/systemd/systemd-boot-fallbackx64.efi"; then
    sbctl sign "$ESP/EFI/systemd/systemd-boot-fallbackx64.efi"
fi

# Sign the UKIs and save them for future updates
sbctl sign -s "$ESP/EFI/Linux/arch-linux.efi"
sbctl sign -s "$ESP/EFI/Linux/arch-linux-fallback.efi"

# The linux package also leaves the bare kernel on the ESP.
# It is not in the boot path, but sign and save it so
# sbctl verify stays clean and updates re-sign it.
sbctl sign -s "$ESP/vmlinuz-linux"

# Sign the snapshot addons that already exist
if test -x /usr/local/bin/snapshot-entries; then
    snapshot-entries
fi

# Check the result
sbctl verify
bootctl status

# Back up the keys in one encrypted file.
# Copy the file outside the PC after this step.
# Save the backup password outside the PC too.
test -d /var/lib/sbctl
test -f "$PCR_PRIVATE_KEY"
test -f "$PCR_PUBLIC_KEY"
test -f /etc/kernel/uki.conf
test -d /root/secure-boot-backup

tar -czf - \
    /var/lib/sbctl \
    "$PCR_PRIVATE_KEY" \
    "$PCR_PUBLIC_KEY" \
    /etc/kernel/uki.conf \
    /root/secure-boot-backup \
    | gpg --pinentry-mode loopback -c --cipher-algo AES256 \
    > "$BACKUP_FILE"

chmod 600 "$BACKUP_FILE"

# Check that the backup can be opened
gpg --pinentry-mode loopback -d "$BACKUP_FILE" | tar -tzf -

# Enroll the keys in the firmware
sbctl status || true

# Enroll my keys and the Microsoft keys.
# Microsoft keys keep Windows and the GPU option ROM working.
sbctl enroll-keys -i -m

# Sign everything again and check the result
sbctl sign-all
sbctl verify
sbctl list-enrolled-keys
bootctl status

exit 0
