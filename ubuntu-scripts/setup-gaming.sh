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

# Heroic and ProtonUp-Qt are not in the Ubuntu archive.
# Flatpak from Flathub is the Ubuntu way to get them, and
# setup-base.sh already installed flatpak system-wide.
sudo flatpak remote-add --if-not-exists flathub \
    https://dl.flathub.org/repo/flathub.flatpakrepo

sudo flatpak install -y flathub \
    com.heroicgameslauncher.hgl \
    net.davidotek.pupgui2

exit 0
