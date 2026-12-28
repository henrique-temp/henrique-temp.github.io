#!/usr/bin/env bash

# Gaming tools. Optional prototype: run it only if this
# machine is for games.
#
# Run after setup-base.sh, as your user, not with sudo.
# Safe to run again.

# Set protections for the following script
set -euo pipefail

if [[ "$EUID" == "0" ]]; then
    exit 1
fi

# AUR packages through paru, in a clean chroot.
AUR_PACKAGES=(
    heroic-games-launcher-bin
    protonup-qt
)

paru -S --needed "${AUR_PACKAGES[@]}"

exit 0
