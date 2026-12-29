#!/usr/bin/env bash
set -euo pipefail
if [[ "$EUID" != "0" ]]; then echo "install.sh: run as root" >&2; exit 1; fi
cd "$(dirname "$0")"
install -Dm755 esp-backup /usr/local/bin/esp-backup
install -Dm644 esp-backup.1 /usr/local/share/man/man1/esp-backup.1
exit 0
