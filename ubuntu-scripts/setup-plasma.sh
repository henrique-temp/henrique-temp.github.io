#!/usr/bin/env bash

# Install the KDE Plasma desktop, without Kubuntu.
#
# This script is optional: setup-base.sh prepared the system
# without choosing a desktop, and this is one of the choices.
# Run only the desktop script you want.
#
# Ubuntu and Kubuntu share the same archive. The Kubuntu
# brand lives in the kubuntu-desktop metapackage and in
# configuration packages like kubuntu-settings-desktop, not
# in the Plasma packages themselves. So Plasma is installed
# here piece by piece, with no metapackage at all, with
# --no-install-recommends so nothing arrives by suggestion,
# and with negative pins so no kubuntu-* package can be
# pulled in later by accident. The end of the script checks
# that dpkg finds no kubuntu-* package installed.
#
# Desktop programs are not this script's business: no
# browser, no office suite, nothing beyond the desktop
# itself, its file manager and its terminal.
#
# Run after setup-base.sh, as your user, not with sudo.
# Safe to run again.

# Set protections for the following script
set -euo pipefail

if [[ "$EUID" == "0" ]]; then
    exit 1
fi

export DEBIAN_FRONTEND=noninteractive

# The Kubuntu brand stays out, permanently. The Plymouth
# and SDDM themes have their own package names, so they
# get their own pins.
sudo install -Dm644 /dev/stdin /etc/apt/preferences.d/no-kubuntu.pref <<'EOF'
Package: kubuntu-*
Pin: release a=*
Pin-Priority: -10

Package: plymouth-theme-kubuntu-*
Pin: release a=*
Pin-Priority: -10

Package: sddm-theme-kubuntu-*
Pin: release a=*
Pin-Priority: -10
EOF

sudo apt-get update

# The desktop itself: shell, workspace, compositor and the
# Wayland session. Wayland only, like the rest of the set;
# the X11 session package stays out.
DESKTOP_PACKAGES=(
    breeze
    breeze-gtk-theme
    breeze-icon-theme
    kwin-wayland
    plasma-desktop
    plasma-session-wayland
    plasma-workspace
    systemsettings
)

# The pieces a Plasma session expects around it: network,
# sound and power applets, Bluetooth, the polkit agent and
# the portal backend.
SESSION_PACKAGES=(
    bluedevil
    plasma-nm
    plasma-pa
    polkit-kde-agent-1
    powerdevil
    xdg-desktop-portal-kde
)

# Login screen and boot splash. SDDM with its default
# theme, Plymouth with the spinner theme: no Kubuntu
# artwork on either.
LOGIN_PACKAGES=(
    plymouth
    plymouth-theme-spinner
    sddm
)

# The two programs that are part of the desktop itself.
PROGRAM_PACKAGES=(
    dolphin
    konsole
)

# Everything in a single transaction, and nothing by
# recommendation: what is not named here does not arrive.
sudo apt-get install -y --no-install-recommends \
    "${DESKTOP_PACKAGES[@]}" \
    "${SESSION_PACKAGES[@]}" \
    "${LOGIN_PACKAGES[@]}" \
    "${PROGRAM_PACKAGES[@]}"

# Plymouth spinner in the initramfs, the same splash the
# Umbriel desktop uses.
sudo plymouth-set-default-theme spinner
sudo update-initramfs -u -k all

# Login screen at boot, without starting it now: it would
# take over the terminal this script is running in.
sudo systemctl enable sddm.service
sudo systemctl set-default graphical.target

# The check this script exists for: no Kubuntu package
# may be installed. If one ever appears, fail loudly
# instead of letting the brand in through a dependency.
if dpkg-query -W -f='${db:Status-Status} ${Package}\n' 'kubuntu-*' 2> /dev/null \
    | grep -q '^installed '; then
    echo "kubuntu-* package installed, refusing to finish" >&2
    exit 1
fi

exit 0
