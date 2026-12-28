#!/usr/bin/env bash

# Show the Secure Boot, TPM and LUKS state.
# Installs nothing; safe to run any time.

# Set protections for the following script
set -euo pipefail

# Load DISK from disk.conf, in this folder
# Read the config files next to this script,
# wherever it is run from
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

source "$SCRIPT_DIR/disk.conf"
ROOT="${DISK}2"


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

bootctl status
if command -v sbctl >/dev/null; then
    sbctl status || true
    sbctl verify
    sbctl list-enrolled-keys
fi
systemd-cryptenroll --tpm2-device=list
systemd-cryptenroll "$ROOT"
lsblk -f "$DISK"

exit 0
