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

# Boot entries for snapshots, managed by the snapshot-entries
# program below. Every entry boots the same UKI; a signed
# cmdline addon carries the rootflags of its snapshot. The
# path unit reconciles the ESP whenever /.snapshots changes,
# and signing is skipped until the secure-boot keys exist.
sudo install -Dm755 /dev/stdin /usr/local/bin/snapshot-entries <<'EOF'
#!/usr/bin/env bash

# snapshot-entries: systemd-boot entries for Snapper snapshots.
#
# Every entry boots the same UKI; a signed cmdline addon
# carries the rootflags of its snapshot, so an older root
# can be booted straight from the boot menu.
#
#   snapshot-entries            sync (the default)
#   snapshot-entries sync       reconcile entries with Snapper
#   snapshot-entries list       snapshots and their entry state
#   snapshot-entries status     diagnose ESP, UKI, addons, unit
#   snapshot-entries prune      remove orphan entries only
#   snapshot-entries rollback N boot snapshot N once, next boot
#
# Settings live in /etc/snapshot-entries.conf.

set -euo pipefail

# Defaults, overridden by the config file
KEEP=5
CONFIG=root
ESP=/boot
UKI=/EFI/Linux/arch-linux.efi
TITLE_PREFIX="Arch Linux"

if [[ -f /etc/snapshot-entries.conf ]]; then
    source /etc/snapshot-entries.conf
fi

ADDONS="$ESP/loader/addons"
ENTRIES="$ESP/loader/entries"
KEY=/var/lib/sbctl/keys/db/db.key

# The newest snapshots, newest first:
# number, date and description, tab separated
snapshots() {
    snapper -c "$CONFIG" --jsonout list | jq -r --argjson keep "$KEEP" '
        .root
        | map(select(.number > 0))
        | sort_by(.number) | reverse | .[:$keep][]
        | "\(.number)\t\(.date)\t\(.description)"
    '
}

entry_file() {
    echo "$ENTRIES/arch-snapshot-$1.conf"
}

addon_file() {
    echo "$ADDONS/snapshot-$1.addon.efi"
}

# One writer at a time: the path unit, the enroll script
# and a manual run never reconcile together
lock() {
    exec 9>/run/snapshot-entries.lock
    flock 9
}

require_root() {
    if [[ "$EUID" != "0" ]]; then
        echo "snapshot-entries: run as root" >&2
        exit 1
    fi
}

sync_entries() {
    require_root
    lock
    mkdir -p "$ADDONS" "$ENTRIES"

    local list created=0 removed=0 signed=0
    list=$(snapshots)

    while IFS=$'\t' read -r number date description; do
        [[ -n "$number" ]] || continue
        local addon entry title sortkey
        addon=$(addon_file "$number")
        entry=$(entry_file "$number")

        # Build the addon once; it never changes.
        # Write beside the target and rename over it, so a
        # power cut never leaves a truncated file in the menu.
        if [[ ! -e "$addon" ]]; then
            ukify build \
                --cmdline="rootflags=subvol=@.snapshots/$number/snapshot" \
                --output="$addon.tmp"
            mv "$addon.tmp" "$addon"
            created=$((created + 1))
        fi

        # Sign when the secure-boot keys already exist.
        # Signing an already signed addon is harmless, so
        # reconciling also repairs unsigned addons.
        if [[ -f "$KEY" ]]; then
            sbctl sign "$addon" > /dev/null
            signed=$((signed + 1))
        fi

        if [[ -n "$description" ]]; then
            title="$TITLE_PREFIX ($date, $description, snapshot $number)"
        else
            title="$TITLE_PREFIX ($date, snapshot $number)"
        fi

        # Snapshots group after the main entries,
        # newest first
        sortkey=$(printf 'arch-snapshot-%06d' $((999999 - number)))

        cat > "$entry.tmp" <<ENTRY
title    $title
sort-key $sortkey
uki      $UKI
extra    /loader/addons/snapshot-$number.addon.efi
ENTRY
        mv "$entry.tmp" "$entry"
    done <<< "$list"

    removed=$(prune_orphans "$list")

    logger -t snapshot-entries \
        "sync: $created addon(s) created, $signed signed, $removed orphan(s) removed"
}

# Remove entries and addons whose snapshot left the list.
# Prints how many orphans were removed.
prune_orphans() {
    local list=$1 removed=0 entry number
    for entry in "$ENTRIES"/arch-snapshot-*.conf; do
        [[ -e "$entry" ]] || continue
        number=${entry##*snapshot-}
        number=${number%.conf}
        if ! cut -f1 <<< "$list" | grep -qx "$number"; then
            rm -f "$entry" "$(addon_file "$number")"
            removed=$((removed + 1))
        fi
    done
    echo "$removed"
}

prune() {
    require_root
    lock
    local removed
    removed=$(prune_orphans "$(snapshots)")
    echo "Removed $removed orphan entr(ies)."
    logger -t snapshot-entries "prune: $removed orphan(s) removed"
}

list_entries() {
    local number date description state
    while IFS=$'\t' read -r number date description; do
        [[ -n "$number" ]] || continue
        if [[ -e "$(entry_file "$number")" && -e "$(addon_file "$number")" ]]; then
            state="entry ok"
        else
            state="no entry"
        fi
        printf '%-6s %s  %-40s %s\n' "$number" "$date" "$description" "$state"
    done <<< "$(snapshots)"
}

status() {
    echo "ESP:        $ESP ($(findmnt -no SOURCE "$ESP" 2>/dev/null || echo 'not mounted'))"
    if [[ -e "$ESP$UKI" ]]; then
        echo "UKI:        $UKI present"
    else
        echo "UKI:        $UKI MISSING"
    fi
    if [[ -f "$KEY" ]]; then
        echo "Signing:    sbctl key present, addons are signed on sync"
    else
        echo "Signing:    no sbctl key yet, addons unsigned"
    fi
    echo "Path unit:  $(systemctl is-active snapshot-entries.path 2>/dev/null || true)"
    local entries addons
    entries=$(ls "$ENTRIES"/arch-snapshot-*.conf 2>/dev/null | wc -l)
    addons=$(ls "$ADDONS"/snapshot-*.addon.efi 2>/dev/null | wc -l)
    echo "Entries:    $entries entr(ies), $addons addon(s), keeping $KEEP snapshot(s)"
}

rollback() {
    require_root
    local number=${1:-}
    if [[ -z "$number" ]]; then
        echo "usage: snapshot-entries rollback N" >&2
        exit 1
    fi
    if [[ ! -e "$(entry_file "$number")" ]]; then
        echo "snapshot-entries: no entry for snapshot $number" >&2
        exit 1
    fi
    # One boot only: if it fails, the next boot is normal again
    bootctl set-oneshot "arch-snapshot-$number.conf"
    echo "Next boot: snapshot $number. The boot after that returns to normal."
    logger -t snapshot-entries "rollback: snapshot $number set for next boot"
}

case "${1:-sync}" in
    sync)     sync_entries ;;
    list)     list_entries ;;
    status)   status ;;
    prune)    prune ;;
    rollback) rollback "${2:-}" ;;
    *)
        echo "usage: snapshot-entries [sync|list|status|prune|rollback N]" >&2
        exit 1
        ;;
esac

exit 0
EOF

# Settings for snapshot-entries. Created once; edit freely,
# re-running this setup does not overwrite it.
if [[ ! -f /etc/snapshot-entries.conf ]]; then
    sudo install -Dm644 /dev/stdin /etc/snapshot-entries.conf <<'EOF'
# How many of the newest snapshots get a boot entry
KEEP=5

# Snapper config name
CONFIG=root

# Where the ESP is mounted and which UKI the entries boot
ESP=/boot
UKI=/EFI/Linux/arch-linux.efi

# Start of every snapshot entry title
TITLE_PREFIX="Arch Linux"
EOF
fi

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
