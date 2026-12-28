#!/usr/bin/env bash

# Set up Snapper snapshots of the root subvolume, with
# grub-btrfs putting them in the GRUB menu.
#
# Run first, right after the first boot of the installed system,
# so every later script runs with a snapshot to fall back to.
#
# Run as your user, not with sudo. Safe to run again: the
# configuration is created once and the first snapshot only
# when the config is new.
#
# grub-btrfs is not in the Ubuntu archive, so it comes from
# upstream, pinned to a release, installed with make install.
# apt does not know about those files; re-running this script
# is how it gets updated. The entries are plain text in
# grub.cfg and the kernel they boot is signed by Canonical,
# so Secure Boot does not care.
#
# On the encrypted variants /boot is a separate ext4
# partition, outside the snapshot. grub-btrfs detects that
# and lists the kernels present in /boot today, one entry
# per snapshot and kernel, varying only the rootflags.
# Pairing kernel and snapshot is then a menu choice: pick
# the kernel from the snapshot's time, because apt keeps
# the old kernels in /boot. Without encryption /boot is
# inside the snapshot and the pairing is exact by itself.
#
# Snapper snapshots are read-only, so a snapshot boots
# read-only: it is a rescue, not a home. /home, /var/log
# and /var/cache are their own subvolumes and stay writable.
# To stay on a snapshot, run snapper rollback from inside
# it and reboot.
#
# What Ubuntu still does not have is snap-pac: no snapshots
# around apt transactions. Timeline snapshots only.

# Set protections for the following script
set -euo pipefail

if [[ "$EUID" == "0" ]]; then
    exit 1
fi

export DEBIAN_FRONTEND=noninteractive

# snapper itself, plus what grub-btrfs needs: gawk for the
# menu generator, inotify-tools for its daemon, and git and
# make to fetch and install it from upstream.
sudo apt-get update
sudo apt-get install -y snapper gawk inotify-tools git make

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

# grub-btrfs from upstream, pinned. A fresh clone every run,
# so re-running this script is also the update path.
rm -rf /tmp/grub-btrfs
git clone --branch v4.14 --depth 1 \
    https://github.com/Antynea/grub-btrfs.git /tmp/grub-btrfs
sudo make -C /tmp/grub-btrfs install

# Our settings, appended once to the upstream config. The
# config is sourced as bash, so the last assignment wins.
# Five snapshots in the menu, the same number the Arch
# snapshot entries kept, and the root mount options from
# the fstab, so a snapshot boots mounted like the system.
if ! grep -q "ubuntu-scripts" /etc/default/grub-btrfs/config; then
    { cat /etc/default/grub-btrfs/config; cat <<'EOF'

# ubuntu-scripts
GRUB_BTRFS_LIMIT="5"
GRUB_BTRFS_ROOTFLAGS="noatime,compress=zstd:5"
EOF
    } | sudo install -Dm644 /dev/stdin /etc/default/grub-btrfs/config
fi

# The daemon watches /.snapshots and regenerates the menu
# whenever a snapshot is created or deleted.
sudo systemctl enable --now grub-btrfsd.service

# Generate the menu now, so the first snapshot is already
# in it at the next boot.
sudo update-grub
grep -q "snapshots" /boot/grub/grub.cfg

exit 0
