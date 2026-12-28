#!/usr/bin/env bash

# Enroll the TPM 2.0 in the LUKS volume again. No PIN: the
# TPM unlocks the disk by itself, sealed to PCR 7, the
# Secure Boot state and keys.
#
# The install scripts already enroll the TPM from the
# start, so this script is the repair: run it when a
# firmware, Secure Boot or Windows change makes the disk
# ask for the passphrase again. There is no enroll step
# for Secure Boot itself: shim, GRUB and the kernel are
# signed by Canonical and the factory keys stay untouched.

# Set protections for the following script
set -euo pipefail

# Load DISK from disk.conf, in this folder
source ./disk.conf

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

# Secure Boot must already be active, with the factory keys
if ! grep -q "SecureBoot enabled" <<< "$(mokutil --sb-state)"; then
    exit 1
fi

# The LUKS partition is not always the second one: with the
# unencrypted /boot in front of it, it is the third. Find it
# by its filesystem type instead of assuming a number.
ROOT=$(lsblk -lnpo NAME,FSTYPE "$DISK" | awk '$2 == "crypto_LUKS" { print $1; exit }')

export DEBIAN_FRONTEND=noninteractive

apt-get update
apt-get install -y cryptsetup systemd-cryptsetup tpm2-tools

systemd-cryptenroll --tpm2-device=list

# PCR 7 checks the Secure Boot state and keys. There is no
# signed UKI here, so there is no PCR 11 policy either:
# this is the whole seal, and the passphrase is the fallback.
systemd-cryptenroll \
    --wipe-slot=tpm2 \
    --tpm2-device=auto \
    --tpm2-pcrs=7 \
    --tpm2-with-pin=no \
    "$ROOT"

# The initramfs is what asks the TPM at boot, and crypttab
# already carries tpm2-device=auto from the installation.
update-initramfs -u -k all

systemd-cryptenroll "$ROOT"

exit 0
