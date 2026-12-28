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
# The newest snapshots also get systemd-boot entries, so an
# older root can be booted straight from the boot menu.

# Set protections for the following script
set -euo pipefail

if [[ "$EUID" == "0" ]]; then
    exit 1
fi

sudo pacman -S --needed snapper snap-pac jq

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

# Boot entries for snapshots. Every entry boots the same UKI;
# a signed cmdline addon carries the rootflags of its snapshot.
# The synchronizer reconciles the ESP with the snapshot list
# whenever /.snapshots changes, and signing is skipped until
# the secure-boot keys exist.
sudo install -Dm755 /dev/stdin /usr/local/bin/snapshot-entries <<'EOF'
#!/usr/bin/env bash

# Create one systemd-boot entry per Snapper snapshot.
# Every entry boots the same UKI; a signed cmdline addon
# carries the rootflags of its snapshot.

set -euo pipefail

ESP=/boot
UKI=/EFI/Linux/arch-linux.efi
ADDONS="$ESP/loader/addons"
ENTRIES="$ESP/loader/entries"
KEEP=5

mkdir -p "$ADDONS" "$ENTRIES"

# The newest snapshots, newest first
snapshots=$(snapper -c root --jsonout list | jq -r '
    .root[]
    | select(.number > 0)
    | "\(.number)\t\(.date)\t\(.description)"
' | tail -n "$KEEP")

while IFS=$'\t' read -r number date description; do
    addon="$ADDONS/snapshot-$number.addon.efi"
    entry="$ENTRIES/arch-snapshot-$number.conf"

    # Build the addon once; it never changes
    if [[ ! -e "$addon" ]]; then
        ukify build \
            --cmdline="rootflags=subvol=@.snapshots/$number/snapshot" \
            --output="$addon"
    fi

    # Sign when the secure-boot keys already exist.
    # Signing an already signed addon is harmless, so
    # reconciling also repairs unsigned addons.
    if [[ -f /var/lib/sbctl/keys/db/db.key ]]; then
        sbctl sign "$addon"
    fi

    # The entry itself is plain text
    if [[ -n "$description" ]]; then
        title="Arch Linux ($date, $description, snapshot $number)"
    else
        title="Arch Linux ($date, snapshot $number)"
    fi

    cat > "$entry" <<ENTRY
title   $title
uki     $UKI
extra   /loader/addons/snapshot-$number.addon.efi
ENTRY
done <<< "$snapshots"

# Remove entries and addons of snapshots that are gone
for entry in "$ENTRIES"/arch-snapshot-*.conf; do
    [[ -e "$entry" ]] || continue
    number=${entry##*snapshot-}
    number=${number%.conf}
    if ! cut -f1 <<< "$snapshots" | grep -qx "$number"; then
        rm -f "$entry" "$ADDONS/snapshot-$number.addon.efi"
    fi
done

exit 0
EOF

sudo install -Dm644 /dev/stdin \
    /etc/systemd/system/snapshot-entries.service <<'EOF'
[Unit]
Description=Reconcile systemd-boot snapshot entries

[Service]
Type=oneshot
ExecStart=/usr/local/bin/snapshot-entries
EOF

sudo install -Dm644 /dev/stdin \
    /etc/systemd/system/snapshot-entries.path <<'EOF'
[Unit]
Description=Watch for Snapper snapshot changes

[Path]
PathChanged=/.snapshots

[Install]
WantedBy=multi-user.target
EOF

sudo systemctl enable --now snapshot-entries.path
sudo snapshot-entries

exit 0
