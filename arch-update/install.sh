#!/usr/bin/env bash
set -euo pipefail
if [[ "$EUID" != "0" ]]; then echo "install.sh: run as root" >&2; exit 1; fi
cd "$(dirname "$0")"
install -Dm755 arch-update /usr/local/bin/arch-update
install -Dm644 arch-update.1 /usr/local/share/man/man1/arch-update.1
install -Dm644 arch-update-check.service /etc/systemd/system/arch-update-check.service
systemctl daemon-reload
systemctl enable arch-update-check.service
exit 0
