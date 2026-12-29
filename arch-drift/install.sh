#!/usr/bin/env bash
set -euo pipefail
if [[ "$EUID" != "0" ]]; then
    echo "install.sh: run as root" >&2
    exit 1
fi
cd "$(dirname "$0")"
install -Dm755 arch-drift /usr/local/bin/arch-drift
install -Dm644 arch-drift.1 /usr/local/share/man/man1/arch-drift.1
install -Dm644 manifest /usr/local/share/arch-drift/manifest
exit 0
