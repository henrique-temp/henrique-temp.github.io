#!/usr/bin/env bash

# Set up Snapper snapshots of the root subvolume.
#
# Run first, right after the first boot of the installed system,
# before the secure-boot scripts. That way every later script
# runs with a snapshot to fall back to, and snap-pac photographs
# the system around every pacman transaction from then on.
#
# Run as your user, not with sudo. Safe to run again: the
# configuration is created once and the first snapshot only
# when the config is new.
#
# Snapshots cover the root subvolume only. The ESP is outside
# Btrfs, so the UKIs in /boot are not part of a snapshot.

# Set protections for the following script
set -euo pipefail

if [[ "$EUID" == "0" ]]; then
    exit 1
fi

sudo pacman -S --needed snapper snap-pac

# The bootstrap already mounts @.snapshots on /.snapshots, and
# snapper refuses to create its config over an existing mount,
# so unmount it, let snapper create the config, delete the
# .snapshots subvolume snapper made, and mount @.snapshots back.
if [[ ! -f /etc/snapper/configs/root ]]; then
    sudo umount /.snapshots
    sudo rm -r /.snapshots
    sudo snapper -c root create-config /
    sudo btrfs subvolume delete /.snapshots
    sudo mkdir /.snapshots
    sudo mount -a
    sudo chmod 750 /.snapshots

    # First snapshot: the freshly installed system, before any
    # other setup script touches it.
    sudo snapper -c root create --description "Fresh install"
fi

# Hourly timeline snapshots, cleaned up by age.
sudo systemctl enable --now snapper-timeline.timer
sudo systemctl enable --now snapper-cleanup.timer

exit 0
