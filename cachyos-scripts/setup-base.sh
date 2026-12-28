#!/usr/bin/env bash

# Prepare CachyOS to receive a desktop environment,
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

# Development
# No base-devel on the host: AUR packages build in a clean
# chroot with devtools, and the chroot carries its own
# base-devel. See the paru block below.
DEVELOPMENT_PACKAGES=(
    devtools
    git
)

# Network
NETWORK_PACKAGES=(
    bind
    curl
    openssh
    rsync
    traceroute
    wget
)

# Terminal tools
TERMINAL_PACKAGES=(
    7zip
    bash-completion
    btop
    fastfetch
    fd
    fzf
    jq
    less
    lsof
    man-db
    man-pages
    plocate
    ripgrep
    tree
)

# System maintenance
MAINTENANCE_PACKAGES=(
    arch-audit
    pacman-contrib
    rebuild-detector
    ufw
)

# Hardware and filesystems
# dosfstools is not here: the install-btrfs scripts already install it.
HARDWARE_PACKAGES=(
    ddcutil
    exfatprogs
    fwupd
    lm_sensors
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
    lib32-mesa
    lib32-vulkan-icd-loader
    libva-utils
    mesa
    mesa-utils
    vulkan-icd-loader
    vulkan-tools
    xorg-xwayland
)

# Audio, Bluetooth and codecs
MULTIMEDIA_PACKAGES=(
    alsa-utils
    bluetui
    bluez
    bluez-utils
    ffmpeg
    gst-libav
    gst-plugins-bad
    gst-plugins-good
    gst-plugins-ugly
    lib32-pipewire
    pipewire
    pipewire-alsa
    pipewire-audio
    pipewire-jack
    pipewire-pulse
    realtime-privileges
    wiremix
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
    libnotify
    polkit
    xdg-desktop-portal
    xdg-desktop-portal-gtk
    xdg-user-dirs
    xdg-utils
)

# Fonts
FONT_PACKAGES=(
    awesome-terminal-fonts
    cantarell-fonts
    gsfonts
    inter-font
    noto-fonts
    noto-fonts-cjk
    noto-fonts-emoji
    otf-font-awesome
    ttf-arphic-ukai
    ttf-arphic-uming
    ttf-bitstream-vera
    ttf-dejavu
    ttf-droid
    ttf-lato
    ttf-liberation
    ttf-nerd-fonts-symbols
    ttf-opensans
    ttf-ubuntu-font-family
)

# Everything in a single transaction.
sudo pacman -S --needed \
    "${DEVELOPMENT_PACKAGES[@]}" \
    "${NETWORK_PACKAGES[@]}" \
    "${TERMINAL_PACKAGES[@]}" \
    "${MAINTENANCE_PACKAGES[@]}" \
    "${HARDWARE_PACKAGES[@]}" \
    "${GRAPHICS_PACKAGES[@]}" \
    "${MULTIMEDIA_PACKAGES[@]}" \
    "${DESKTOP_SUPPORT_PACKAGES[@]}" \
    "${FONT_PACKAGES[@]}"

# Create the standard user directories (Documents, Downloads, ...)
xdg-user-dirs-update

# Build the plocate database now instead of waiting for the timer.
sudo systemctl start plocate-updatedb.service

# Firewall: deny incoming, allow outgoing, then turn it on.
# No SSH rule: sshd is not enabled.
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw --force enable

# Weekly package cache cleanup.
sudo systemctl enable --now paccache.timer

# Power profiles and Bluetooth.
sudo systemctl enable --now power-profiles-daemon.service
sudo systemctl enable --now bluetooth.service

# realtime-privileges only works with the user in the realtime
# group. It takes effect on the next login.
sudo usermod -aG realtime "$USER"

# AUR with paru, building in a clean chroot through devtools.
# The local repository lives in /var/cache/paru/pkg, on the
# @cache subvolume, so built packages stay out of snapshots
# like the pacman cache does. It must be writable by
# the user: paru adds packages to it without sudo.
sudo install -d -o "$USER" /var/cache/paru/pkg

# The local repository needs its database from the start,
# even empty: without it every pacman transaction fails
# with "database file for 'aur' does not exist".
if ! test -e /var/cache/paru/pkg/aur.db.tar.gz; then
    repo-add /var/cache/paru/pkg/aur.db.tar.gz
fi

# pacman.conf gains the local repository and its cache dir.
# Whole file rewritten, same as the install-btrfs scripts
# wrote it, plus the [aur] section before everything else.
# The CachyOS repositories stay above the Arch ones, in the
# order the installer wrote them: dropping them here would
# silently turn this back into a plain Arch system.
sudo install -Dm644 /dev/stdin /etc/pacman.conf <<'EOF'
[options]
CacheDir = /var/cache/pacman/pkg/
CacheDir = /var/cache/paru/pkg/
HoldPkg = pacman glibc
Architecture = x86_64 x86_64_v3

Color
CheckSpace
VerbosePkgLists
ParallelDownloads = 20
DownloadUser = alpm

SigLevel = Required DatabaseOptional
LocalFileSigLevel = Optional

[aur]
SigLevel = PackageOptional DatabaseOptional
Server = file:///var/cache/paru/pkg

[cachyos-v3]
Include = /etc/pacman.d/cachyos-v3-mirrorlist

[cachyos-core-v3]
Include = /etc/pacman.d/cachyos-v3-mirrorlist

[cachyos-extra-v3]
Include = /etc/pacman.d/cachyos-v3-mirrorlist

[cachyos]
Include = /etc/pacman.d/cachyos-mirrorlist

[core]
Include = /etc/pacman.d/mirrorlist

[extra]
Include = /etc/pacman.d/mirrorlist

[multilib]
Include = /etc/pacman.d/mirrorlist
EOF

# paru itself comes from the [cachyos] repository, so there
# is no bootstrap build: one pacman transaction installs it.
# From then on paru builds and updates the AUR packages,
# including itself if it ever leaves the repository.
sudo pacman -Sy --needed paru

# paru configuration: local repository and clean chroot
# builds. Clones stay in the default ~/.cache/paru.
mkdir -p "$HOME/.config/paru"
cat > "$HOME/.config/paru/paru.conf" <<'EOF'
[options]
LocalRepo
Chroot
CleanAfter
EOF

# AUR packages every desktop shares, through paru.
AUR_PACKAGES=(
    ttf-ms-fonts
)

paru -S --needed "${AUR_PACKAGES[@]}"

# PipeWire runs as a user service.
systemctl --user enable --now \
    pipewire.service \
    pipewire-pulse.service \
    wireplumber.service

exit 0
