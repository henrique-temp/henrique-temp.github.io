#!/usr/bin/env bash

# Install the Umbriel desktop: Umbriel + Noctalia, the login
# screen, the Plymouth boot splash and the desktop programs.
# This script is optional: setup-base.sh prepared the system
# without choosing a desktop, and this is one of the choices.
#
# Run after setup-base.sh, as your user, not with sudo.
# Safe to run again.

# Set protections for the following script
set -euo pipefail

if [[ "$EUID" == "0" ]]; then
    exit 1
fi

# Compositor, shell, boot splash and the optional
# dependencies they declare: power devices, user avatar,
# thumbnails, network locations and terminal selection.
# The greeter also declares xorg-xinit for X11 sessions,
# which this desktop does not use.
DESKTOP_PACKAGES=(
    accountsservice
    ffmpegthumbnailer
    gvfs-afc
    gvfs-dnssd
    gvfs-mtp
    gvfs-smb
    noctalia
    plymouth
    poppler
    umbriel
    upower
    wtype
    xdg-desktop-portal-umbriel
    xdg-terminal-exec
)

# Login screen: greetd with the Noctalia greeter
LOGIN_PACKAGES=(
    greetd
    noctalia-greeter
)

# Qt/KDE programs, themed to match Noctalia.
# qt6ct-kde is in the AUR, so it cannot go in this
# transaction. See AUR_PACKAGES below.
QT_KDE_PACKAGES=(
    ark
    breeze
    breeze-icons
    dolphin
    gwenview
    kate
    okular
)

# Desktop programs
# TODO: this list is still open.
APPLICATION_PACKAGES=(
    firefox
    kitty
    luciole
)

# AUR packages go through paru, in a clean chroot.
# See the paru block after the transaction below.
AUR_PACKAGES=(
    qt6ct-kde
)

# Plymouth graphical boot splash.
# The configuration goes in before the transaction, like the
# preparation before pacstrap in the install-btrfs scripts: the
# pacman hook then builds the UKIs with Plymouth inside,
# in the same single mkinitcpio run.
# The plymouth hook goes after systemd and before sd-encrypt,
# so the LUKS password prompt is graphical when it appears.
# This rewrites the hooks file from the install-btrfs scripts
# with plymouth added.
echo "HOOKS=(base systemd plymouth autodetect microcode modconf kms keyboard sd-vconsole block sd-encrypt filesystems fsck)" \
    | sudo install -Dm644 /dev/stdin /etc/mkinitcpio.conf.d/99-hooks.conf

# Both quiet and splash: without them Plymouth falls back
# to the details theme and shows the boot messages.
echo "quiet splash" \
    | sudo install -Dm644 /dev/stdin /etc/cmdline.d/10-plymouth.conf

# Everything in a single transaction.
# Installing plymouth triggers the mkinitcpio hook, which
# rebuilds the UKIs with the configuration above.
# The default theme is already bgrt, the firmware
# logo with a spinner under it, so no theme command is needed.
sudo pacman -S --needed \
    "${DESKTOP_PACKAGES[@]}" \
    "${LOGIN_PACKAGES[@]}" \
    "${QT_KDE_PACKAGES[@]}" \
    "${APPLICATION_PACKAGES[@]}"

# AUR packages through paru: clean chroot builds into the
# local repository, configured in setup-base.sh.
paru -S --needed "${AUR_PACKAGES[@]}"

# Sign the rebuilt UKIs again.
# This needs sbctl from secure-boot-enroll.sh, which runs
# before this script.
sudo sbctl sign-all

# Login screen: greetd launches the Noctalia greeter.
sudo install -Dm644 /dev/stdin /etc/greetd/config.toml <<EOF
[terminal]
vt = 1

[default_session]
command = "/usr/bin/noctalia-greeter-session"
user = "greeter"
EOF

# Register the login session with PAM and initialize the
# greeter state directory.
sudo bash /usr/share/noctalia-greeter/setup_greetd_pam.sh
sudo noctalia-greeter-apply-appearance --setup-system

# Enable greetd for the next boot. Starting it now would
# take over the terminal this script is running in.
sudo systemctl enable greetd.service

# Umbriel configuration: copy the packaged starting point.
# Only copy when there is no configuration yet, so running
# this script again never overwrites local changes.
mkdir -p "$HOME/.config/umbriel"
if ! test -f "$HOME/.config/umbriel/config.toml"; then
    cp /usr/share/umbriel/config.toml \
        "$HOME/.config/umbriel/config.toml"
fi

# Portal preferences: copy the Umbriel portal configuration.
# It already prefers Luciole for file dialogs, with GTK as
# the fallback. Same rule: never overwrite local changes.
mkdir -p "$HOME/.config/xdg-desktop-portal"
if ! test -f "$HOME/.config/xdg-desktop-portal/umbriel-portals.conf"; then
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
