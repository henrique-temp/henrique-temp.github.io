#!/usr/bin/env bash

# Install the Umbriel desktop: Umbriel + Noctalia, the login
# screen, the Plymouth boot splash and the desktop programs.
# This script is optional: setup-base.sh prepared the system
# without choosing a desktop, and this is one of the choices.
#
# Umbriel and Noctalia are not in the Ubuntu archive. They
# come from the Noctalia APT repository, which publishes
# packages for Ubuntu 26.04. Firefox comes from the Mozilla
# repository, because the Ubuntu firefox package is a snap.
# Snap is a desktop matter, so snapd is pinned out here,
# in the desktop script, not in setup-base.sh.
#
# Run after setup-base.sh, as your user, not with sudo.
# Safe to run again.

# Set protections for the following script
set -euo pipefail

if [[ "$EUID" == "0" ]]; then
    exit 1
fi

export DEBIAN_FRONTEND=noninteractive

# Snap stays out: pin snapd so no apt package can pull it
# in as a dependency, Firefox included. Delete this pin
# if you ever want snaps.
sudo install -Dm644 /dev/stdin /etc/apt/preferences.d/no-snap.pref <<'EOF'
Package: snapd
Pin: release a=*
Pin-Priority: -10
EOF

# The Noctalia repository: signing key, then the source
# file for Ubuntu 26.04.
wget -O /tmp/nickh-archive-keyring.deb \
    https://pkg.noctalia.dev/deb/nickh-archive-keyring.deb
sudo dpkg -i /tmp/nickh-archive-keyring.deb
sudo wget -O /etc/apt/sources.list.d/noctalia-resolute.sources \
    https://pkg.noctalia.dev/deb/noctalia-resolute.sources

# The Mozilla repository, for the real Firefox .deb.
sudo install -d -m 0755 /etc/apt/keyrings
wget -q https://packages.mozilla.org/apt/repo-signing-key.gpg -O- \
    | sudo install -Dm644 /dev/stdin /etc/apt/keyrings/packages.mozilla.org.asc
sudo install -Dm644 /dev/stdin /etc/apt/sources.list.d/mozilla.sources <<'EOF'
Types: deb
URIs: https://packages.mozilla.org/apt
Suites: mozilla
Components: main
Signed-By: /etc/apt/keyrings/packages.mozilla.org.asc
EOF
sudo install -Dm644 /dev/stdin /etc/apt/preferences.d/mozilla-firefox.pref <<'EOF'
Package: firefox*
Pin: origin packages.mozilla.org
Pin-Priority: 1000
EOF

sudo apt-get update

# Compositor, shell, boot splash and the optional
# dependencies they declare: power devices, user avatar,
# thumbnails, network locations and terminal selection.
# gvfs-backends is the Ubuntu name for the gvfs backends
# Arch splits into gvfs-afc, gvfs-dnssd, gvfs-mtp, gvfs-smb.
DESKTOP_PACKAGES=(
    accountsservice
    ffmpegthumbnailer
    gvfs-backends
    noctalia
    plymouth
    plymouth-theme-spinner
    poppler-utils
    umbriel
    upower
    wtype
    xdg-desktop-portal-umbriel
    xdg-terminal-exec
)

# Login screen: greetd with the Noctalia greeter.
# The Ubuntu packages already configure greetd to launch
# noctalia-greeter-session, so there is no config to write
# here, unlike on Arch.
LOGIN_PACKAGES=(
    greetd
    noctalia-greeter
)

# Qt/KDE programs, themed to match Noctalia.
# qt6ct is in the archive; qt6ct-kde, the AUR variant with
# the KDE file dialogs, is not.
QT_KDE_PACKAGES=(
    ark
    breeze
    breeze-icon-theme
    dolphin
    gwenview
    kate
    okular
    qt6ct
)

# Desktop programs
# TODO: this list is still open.
APPLICATION_PACKAGES=(
    firefox
    kitty
    luciole
)

# Everything in a single transaction.
sudo apt-get install -y \
    "${DESKTOP_PACKAGES[@]}" \
    "${LOGIN_PACKAGES[@]}" \
    "${QT_KDE_PACKAGES[@]}" \
    "${APPLICATION_PACKAGES[@]}"

# Plymouth in the initramfs. The GRUB command line already
# carries quiet splash, from the install script, and the
# default theme on UEFI is the firmware logo with a
# spinner under it. Nothing is signed again afterwards:
# the initramfs is not signed in the Canonical chain, only
# shim, GRUB and the kernel are.
sudo update-initramfs -u -k all

# Enable greetd for the next boot. Starting it now would
# take over the terminal this script is running in.
sudo systemctl enable greetd.service

# Umbriel configuration: copy the packaged starting point.
# Only copy when there is no configuration yet, so running
# this script again never overwrites local changes.
mkdir -p "$HOME/.config/umbriel"
if [[ -f /usr/share/umbriel/config.toml && ! -f "$HOME/.config/umbriel/config.toml" ]]; then
    cp /usr/share/umbriel/config.toml \
        "$HOME/.config/umbriel/config.toml"
fi

# Portal preferences: copy the Umbriel portal configuration.
# It already prefers Luciole for file dialogs, with GTK as
# the fallback. Same rule: never overwrite local changes.
mkdir -p "$HOME/.config/xdg-desktop-portal"
if [[ -f /usr/share/xdg-desktop-portal/umbriel-portals.conf && ! -f "$HOME/.config/xdg-desktop-portal/umbriel-portals.conf" ]]; then
    cp /usr/share/xdg-desktop-portal/umbriel-portals.conf \
        "$HOME/.config/xdg-desktop-portal/umbriel-portals.conf"
fi

# Qt programs follow the qt6ct theme settings.
mkdir -p "$HOME/.config/environment.d"
echo "QT_QPA_PLATFORMTHEME=qt6ct" > "$HOME/.config/environment.d/qt.conf"

# Qt theme: Breeze style and icons, file dialogs through
# the portal so Luciole answers them. The color scheme is
# still open, so no custom palette is set here.
# Same rule as above: never overwrite local changes.
mkdir -p "$HOME/.config/qt6ct"
if ! test -f "$HOME/.config/qt6ct/qt6ct.conf"; then
    cat > "$HOME/.config/qt6ct/qt6ct.conf" <<EOF
[Appearance]
custom_palette=false
icon_theme=breeze-dark
standard_dialogs=xdgdesktopportal
style=Breeze
EOF
fi

# TODO: session setup done by hand, not by this script:
# - Noctalia autostart in the Umbriel configuration
# - Noctalia native polkit agent, shell.polkit_agent
# - qt6ct color scheme, still undecided

exit 0
