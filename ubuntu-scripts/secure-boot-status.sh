#!/usr/bin/env bash

# Show the Secure Boot, TPM and LUKS state.
# Installs nothing; safe to run any time.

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

mokutil --sb-state
efibootmgr -v
systemd-cryptenroll --tpm2-device=list

# The LUKS partition is not always the second one: with the
# unencrypted /boot in front of it, it is the third. Find it
# by its filesystem type instead of assuming a number.
ROOT=$(lsblk -lnpo NAME,FSTYPE "$DISK" | awk '$2 == "crypto_LUKS" { print $1; exit }')

if [[ -n "$ROOT" ]]; then
    systemd-cryptenroll "$ROOT"
fi
lsblk -f "$DISK"

exit 0
