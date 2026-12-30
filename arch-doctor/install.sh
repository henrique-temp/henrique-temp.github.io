#!/usr/bin/env bash
set -euo pipefail
if [[ "$EUID" != "0" ]]; then echo "install.sh: run as root" >&2; exit 1; fi
cd "$(dirname "$0")"
install -Dm755 arch-doctor /usr/local/bin/arch-doctor
install -Dm644 arch-doctor.1 /usr/local/share/man/man1/arch-doctor.1
exit 0
