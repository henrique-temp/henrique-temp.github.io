#!/usr/bin/env bash

# Set up Snapper snapshots of the root subvolume.
#
# Run first, right after the first boot of the installed system,
# so every later script runs with a snapshot to fall back to.
#
# Run as your user, not with sudo. Safe to run again: the
# configuration is created once and the first snapshot only
# when the config is new.
#
# What Ubuntu does not have: snap-pac and grub-btrfs are not
# in the archive, so there are no snapshots around apt
# transactions and no snapshot entries in the GRUB menu.
# Snapshots are timeline only, and a rollback is manual,
# from the LiveCD. On the encrypted variants /boot is
# outside the snapshot, and apt keeps the old kernels
# there, so kernel and snapshot can be paired by hand.

# Set protections for the following script
set -euo pipefail

if [[ "$EUID" == "0" ]]; then
    exit 1
fi

export DEBIAN_FRONTEND=noninteractive

sudo apt-get update
sudo apt-get install -y snapper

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
