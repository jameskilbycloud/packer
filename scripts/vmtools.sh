#!/usr/bin/env bash
# =============================================================================
# vmtools.sh — Verify and configure open-vm-tools
# Runs inside the VM during the Packer build via shell provisioner.
# =============================================================================
set -euo pipefail

echo "==> Checking open-vm-tools installation..."

# Wait for apt lock
while fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1; do
  sleep 2
done

# The loop above only proves the lock is free at one instant: apt-daily /
# unattended-upgrades can grab it between our apt-get calls (seen on a
# 26.04 desktop build, run 49489224210: "Could not get lock
# /var/lib/dpkg/lock-frontend ... held by process 1382 (apt-get)", exit 100).
# DPkg::Lock::Timeout makes every apt-get below wait up to 10 min instead.
APT_LOCK_WAIT=(-o DPkg::Lock::Timeout=600)

# True if the package is installed. One package per call, and no pipe:
# `dpkg -l a b` exits 1 when either name is unknown to dpkg, and under
# pipefail that failed `dpkg -l gdm3 lightdm | grep -q` on both desktops
# (GNOME has no lightdm, Xubuntu no gdm3), so the desktop branch never ran.
installed() {
  [[ "$(dpkg-query -W -f='${Status}' "$1" 2>/dev/null)" == *"ok installed" ]]
}

# Install open-vm-tools if not already present (autoinstall should have done this)
if ! installed open-vm-tools; then
  echo "==> open-vm-tools not found — installing..."
  apt-get "${APT_LOCK_WAIT[@]}" update -y
  DEBIAN_FRONTEND=noninteractive apt-get "${APT_LOCK_WAIT[@]}" install -y open-vm-tools
else
  echo "==> open-vm-tools is already installed."
fi

# Install desktop variant if a display manager is present (GDM3 on the GNOME
# desktop, LightDM on Xubuntu)
if installed gdm3 || installed lightdm; then
  if ! installed open-vm-tools-desktop; then
    echo "==> Desktop environment detected — installing open-vm-tools-desktop..."
    DEBIAN_FRONTEND=noninteractive apt-get "${APT_LOCK_WAIT[@]}" install -y open-vm-tools-desktop
  else
    echo "==> open-vm-tools-desktop is already installed."
  fi
fi

echo "==> Enabling and starting open-vm-tools service..."
systemctl enable open-vm-tools || true
systemctl start open-vm-tools || true

echo "==> Verifying vmtoolsd is running..."
if systemctl is-active --quiet open-vm-tools; then
  echo "==> open-vm-tools is active."
else
  echo "WARNING: open-vm-tools service is not active — check journalctl -u open-vm-tools"
fi

echo "==> VMware tools version info:"
vmware-toolbox-cmd --version 2>/dev/null || vmtoolsd --version 2>/dev/null || echo "(version check unavailable)"

echo "==> vmtools.sh complete."
