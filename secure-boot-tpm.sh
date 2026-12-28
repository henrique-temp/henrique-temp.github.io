#!/usr/bin/env bash

# Enroll the TPM in the LUKS volume. No PIN: the TPM
# unlocks the disk by itself.
#
# Run after secure-boot-enroll.sh and a reboot with
# Secure Boot enabled. Run it again to repair the TPM
# slot after a firmware, Secure Boot or Windows change.

# Set protections for the following script
set -euo pipefail

# Load DISK from disk.conf, in this folder
# Read the config files next to this script,
# wherever it is run from
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

source "$SCRIPT_DIR/disk.conf"
ROOT="${DISK}2"

PCR_PUBLIC_KEY="/etc/systemd/tpm2-pcr-public-key-initrd.pem"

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

# Secure Boot must already be active
if ! grep -q "Secure Boot: enabled" <<< "$(bootctl status)"; then
    exit 1
fi

systemd-cryptenroll --tpm2-device=list
sbctl verify

# PCR 7 checks the Secure Boot state and keys.
# The signed PCR 11 policy checks the UKI.
# The initrd policy reference only allows unlocking in the initrd.
systemd-cryptenroll \
    --wipe-slot=tpm2 \
    --tpm2-device=auto \
    --tpm2-pcrs=7 \
    --tpm2-public-key="$PCR_PUBLIC_KEY" \
    --tpm2-public-key-pcrs=11 \
    --tpm2-public-key-policyref=initrd \
    --tpm2-with-pin=no \
    "$ROOT"

systemd-cryptenroll "$ROOT"

exit 0
