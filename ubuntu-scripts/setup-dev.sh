#!/usr/bin/env bash

# Development tools. Optional prototype: run it only if
# this machine is for programming.
#
# Run after setup-base.sh, as your user, not with sudo.
# Safe to run again.

# Set protections for the following script
set -euo pipefail

if [[ "$EUID" == "0" ]]; then
    exit 1
fi

export DEBIAN_FRONTEND=noninteractive

# Visual Studio Code from the Microsoft repository, the
# Ubuntu equivalent of the AUR package. The snap is pinned
# out in setup-base.sh.
sudo install -d -m 0755 /etc/apt/keyrings
wget -qO- https://packages.microsoft.com/keys/microsoft.asc \
    | gpg --dearmor \
    | sudo tee /etc/apt/keyrings/packages.microsoft.gpg > /dev/null
sudo install -Dm644 /dev/stdin /etc/apt/sources.list.d/vscode.sources <<'EOF'
Types: deb
URIs: https://packages.microsoft.com/repos/code
Suites: stable
Components: main
Architectures: amd64
Signed-By: /etc/apt/keyrings/packages.microsoft.gpg
EOF

sudo apt-get update
sudo apt-get install -y code

exit 0
