#!/usr/bin/env bash

# Development tools. Optional prototype: run it only if
# this machine is for programming.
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
    visual-studio-code-bin
)

paru -S --needed "${AUR_PACKAGES[@]}"

exit 0
