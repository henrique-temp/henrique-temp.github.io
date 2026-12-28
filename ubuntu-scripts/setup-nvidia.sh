#!/usr/bin/env bash

# Install the NVIDIA open kernel modules for the GTX 1660
# (Turing), the Canonical way: ubuntu-drivers picks the
# recommended driver and installs the kernel module
# prebuilt and signed by Canonical, so Secure Boot accepts
# it with no MOK enrollment and no DKMS build on this PC.
#
# Run after setup-snapper.sh, before setup-base.sh.
# Run as your user, not with sudo. Safe to run again.

# Set protections for the following script
set -euo pipefail

if [[ "$EUID" == "0" ]]; then
    exit 1
fi

export DEBIAN_FRONTEND=noninteractive

sudo apt-get update
sudo apt-get install -y ubuntu-drivers-common

# What Ubuntu recommends for this card, then install it.
# For the GTX 1660 the recommendation is the -open driver.
ubuntu-drivers devices
sudo ubuntu-drivers install

# Kernel mode setting for the NVIDIA DRM driver, which Wayland
# compositors expect.
echo "options nvidia_drm modeset=1 fbdev=1" \
    | sudo install -Dm644 /dev/stdin /etc/modprobe.d/nvidia.conf

# Early KMS: load the modules from the initramfs so the console
# and the compositor start on the NVIDIA driver, not on the
# firmware framebuffer.
echo 'add_drivers+=" nvidia nvidia_modeset nvidia_uvm nvidia_drm "' \
    | sudo install -Dm644 /dev/stdin /etc/dracut.conf.d/10-nvidia.conf
sudo update-initramfs -u -k all

# Preserve video memory across suspend, hibernate and resume.
sudo systemctl enable \
    nvidia-suspend.service \
    nvidia-hibernate.service \
    nvidia-resume.service

exit 0
