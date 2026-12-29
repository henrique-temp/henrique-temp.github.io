#!/usr/bin/env bash
set -euo pipefail
if [[ "$EUID" != "0" ]]; then echo "install.sh: run as root" >&2; exit 1; fi
cd "$(dirname "$0")"
install -Dm755 snapshot-space /usr/local/bin/snapshot-space
install -Dm644 snapshot-space.1 /usr/local/share/man/man1/snapshot-space.1
exit 0
