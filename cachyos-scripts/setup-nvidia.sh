#!/usr/bin/env bash

# Install the NVIDIA open kernel modules for the GTX 1660 (Turing)
# and wire them into the boot: early KMS in the UKIs and the
# suspend/resume services.
#
# Run after the secure-boot scripts, before setup-base.sh.
# Run as your user, not with sudo. Safe to run again.
#
# The prebuilt linux-cachyos-nvidia-open package matches the
# linux-cachyos kernel, which is the only kernel here. A second
# kernel would need its own module package, or the DKMS variant.

# Set protections for the following script
set -euo pipefail

if [[ "$EUID" == "0" ]]; then
    exit 1
fi

# Driver packages.
sudo pacman -S --needed \
    linux-cachyos-nvidia-open \
    nvidia-utils \
    lib32-nvidia-utils \
    egl-wayland2

# Kernel mode setting for the NVIDIA DRM driver, which Wayland
# compositors expect.
echo "options nvidia_drm modeset=1 fbdev=1" \
    | sudo install -Dm644 /dev/stdin /etc/modprobe.d/nvidia.conf

# Early KMS: load the modules from the initramfs so the console
# and the compositor start on the NVIDIA driver, not on the
# firmware framebuffer.
echo "MODULES=(nvidia nvidia_modeset nvidia_uvm nvidia_drm)" \
    | sudo install -Dm644 /dev/stdin /etc/mkinitcpio.conf.d/nvidia.conf

# Rebuild the UKIs with the modules inside, then sign them again
# for Secure Boot.
sudo mkinitcpio -P
sudo sbctl sign-all

# Preserve video memory across suspend, hibernate and resume.
sudo systemctl enable \
    nvidia-suspend.service \
    nvidia-hibernate.service \
    nvidia-resume.service

exit 0
