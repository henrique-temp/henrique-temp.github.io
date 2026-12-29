#!/usr/bin/env bash

# Install snapshot-entries: systemd-boot entries for the
# newest Snapper snapshots, each booting the same UKI with
# a signed cmdline addon carrying its rootflags.
#
# Run as root, from the unpacked package:
#
#   sudo bash install.sh
#
# Needs: snapper and systemd-ukify. Signing uses sbctl
# when its key exists; without it addons stay unsigned.

set -euo pipefail

if [[ "$EUID" != "0" ]]; then
    echo "install.sh: run as root" >&2
    exit 1
fi

cd "$(dirname "$0")"
# snapper is required: without it there are no snapshots
# to make entries for.
if ! command -v snapper > /dev/null; then
    echo "install.sh: snapper is required" >&2
    exit 1
fi

install -Dm755 snapshot-entries /usr/local/bin/snapshot-entries
install -Dm644 snapshot-entries.1 \
    /usr/local/share/man/man1/snapshot-entries.1

# Configuration is created once and never overwritten
if [[ ! -f /etc/snapshot-entries.conf ]]; then
    install -Dm644 snapshot-entries.conf /etc/snapshot-entries.conf
fi

install -Dm644 snapshot-entries.service \
    /etc/systemd/system/snapshot-entries.service
install -Dm644 snapshot-entries.path \
    /etc/systemd/system/snapshot-entries.path

systemctl daemon-reload
systemctl enable --now snapshot-entries.path
snapshot-entries sync
snapshot-entries status

exit 0
