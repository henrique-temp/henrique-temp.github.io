#!/usr/bin/env bash

# Prepare Ubuntu to receive a desktop environment,
# without installing one: no compositor, no shell, no display
# manager, no desktop-specific portal backend and no polkit
# agent. Those belong to the desktop step, whichever desktop
# that turns out to be.
#
# Run as your user, not with sudo. Safe to run again.

# Set protections for the following script
set -euo pipefail

if [[ "$EUID" == "0" ]]; then
    exit 1
fi

export DEBIAN_FRONTEND=noninteractive

# 32-bit libraries for games: the i386 architecture, the
# Ubuntu equivalent of the Arch multilib repository.
sudo dpkg --add-architecture i386
sudo apt-get update

# Development
# No build-essential on the host, same decision as on Arch:
# tools with their own version come from Homebrew, in
# setup-dev.sh, and there is no AUR here to build for.
DEVELOPMENT_PACKAGES=(
    git
)

# Network
NETWORK_PACKAGES=(
    bind9-dnsutils
    curl
    openssh-client
    rsync
    traceroute
    wget
)

# Terminal tools
# fd-find installs the binary as fdfind, not fd.
TERMINAL_PACKAGES=(
    7zip
    bash-completion
    btop
    fastfetch
    fd-find
    fzf
    jq
    less
    lsof
    man-db
    manpages
    plocate
    ripgrep
    tree
)

# System maintenance
# No arch-audit or rebuild-detector here: unattended-upgrades
# is the Canonical piece, security updates by itself.
MAINTENANCE_PACKAGES=(
    ufw
    unattended-upgrades
)

# Hardware and filesystems
# dosfstools is not here: the install script already installs it.
HARDWARE_PACKAGES=(
    ddcutil
    exfatprogs
    fwupd
    lm-sensors
    ntfs-3g
    pciutils
    power-profiles-daemon
    smartmontools
    udisks2
    usbutils
)

# Graphics stack, without a vendor driver.
# The NVIDIA driver has its own script, setup-nvidia.sh.
GRAPHICS_PACKAGES=(
    libgl1-mesa-dri:i386
    libvulkan1
    libvulkan1:i386
    mesa-utils
    mesa-vulkan-drivers
    mesa-vulkan-drivers:i386
    vulkan-tools
    xwayland
)

# Audio, Bluetooth and codecs
# No bluetui or wiremix in the archive; the shell covers it.
# realtime-privileges is also Arch-only: rtkit, which
# PipeWire already uses on Ubuntu, does that job here.
MULTIMEDIA_PACKAGES=(
    alsa-utils
    bluez
    ffmpeg
    gstreamer1.0-libav
    gstreamer1.0-plugins-bad
    gstreamer1.0-plugins-good
    gstreamer1.0-plugins-ugly
    libspa-0.2-bluetooth
    pipewire
    pipewire-alsa
    pipewire-audio
    pipewire-pulse
    wireplumber
)

# Desktop support: the substrate every desktop expects to find.
# The GTK portal backend is the generic fallback; the
# desktop-specific backend comes with the desktop.
DESKTOP_SUPPORT_PACKAGES=(
    flatpak
    gnome-keyring
    gvfs
    hicolor-icon-theme
    libnotify-bin
    polkitd
    xdg-desktop-portal
    xdg-desktop-portal-gtk
    xdg-user-dirs
    xdg-utils
)

# Fonts
FONT_PACKAGES=(
    fonts-arphic-ukai
    fonts-arphic-uming
    fonts-cantarell
    fonts-dejavu
    fonts-font-awesome
    fonts-inter
    fonts-lato
    fonts-liberation
    fonts-noto
    fonts-noto-cjk
    fonts-noto-color-emoji
    fonts-opensans
    fonts-ubuntu
    gsfonts
)

# Everything in a single transaction.
sudo apt-get install -y \
    "${DEVELOPMENT_PACKAGES[@]}" \
    "${NETWORK_PACKAGES[@]}" \
    "${TERMINAL_PACKAGES[@]}" \
    "${MAINTENANCE_PACKAGES[@]}" \
    "${HARDWARE_PACKAGES[@]}" \
    "${GRAPHICS_PACKAGES[@]}" \
    "${MULTIMEDIA_PACKAGES[@]}" \
    "${DESKTOP_SUPPORT_PACKAGES[@]}" \
    "${FONT_PACKAGES[@]}"

# Snap stays out: pin snapd so no apt package can pull it
# in as a dependency, Firefox included. Firefox itself
# comes from the Mozilla repository, in setup-umbriel.sh.
# Delete this pin if you ever want snaps.
sudo install -Dm644 /dev/stdin /etc/apt/preferences.d/no-snap.pref <<'EOF'
Package: snapd
Pin: release a=*
Pin-Priority: -10
EOF

# Create the standard user directories (Documents, Downloads, ...)
xdg-user-dirs-update

# Build the plocate database now instead of waiting for the timer.
sudo systemctl start plocate-updatedb.service

# Firewall: deny incoming, allow outgoing, then turn it on.
# No SSH rule: sshd is not installed.
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw --force enable

# Security updates by themselves, the Canonical default.
sudo systemctl enable --now unattended-upgrades.service

# Power profiles and Bluetooth.
sudo systemctl enable --now power-profiles-daemon.service
sudo systemctl enable --now bluetooth.service

# PipeWire runs as a user service.
systemctl --user enable --now \
    pipewire.service \
    pipewire-pulse.service \
    wireplumber.service

exit 0
