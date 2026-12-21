#!/usr/bin/env bash
# =============================================================================
# desktop.sh — Desktop-specific package installation (GNOME or Xfce)
# Runs inside the VM during the Packer build via shell provisioner, after
# setup.sh. Installs desktop packages here rather than via autoinstall
# packages: because their postinst scripts (GDM3/X session hooks, snapd
# seeding) deadlock in subiquity's headless chroot. Installing on a
# fully-booted system avoids this entirely.
# =============================================================================
set -euo pipefail

echo "==> Waiting for apt lock to be released..."
while fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1; do
  sleep 2
done

# The loop above only proves the lock is free at one instant: apt-daily /
# unattended-upgrades can grab it between our apt-get calls (seen on a
# 26.04 desktop build, run 49489224210: "Could not get lock
# /var/lib/dpkg/lock-frontend ... held by process 1382 (apt-get)", exit 100).
# DPkg::Lock::Timeout makes every apt-get below wait up to 10 min instead.
APT_LOCK_WAIT=(-o DPkg::Lock::Timeout=600)

# setup.sh cleans /var/lib/apt/lists/* at the end — refresh before installing.
echo "==> Updating package index..."
apt-get "${APT_LOCK_WAIT[@]}" update -y

# DESKTOP_FLAVOUR picks the desktop (set per source in ubuntu.pkr.hcl):
#   ubuntu  (default) — GNOME on GDM3; Ubuntu's own desktop.
#   xubuntu           — Xfce on LightDM. X11 only, no Wayland session, so
#                       X11-only screen capture/input tools (e.g. NVIDIA NOCA
#                       computer-use controllers) work without changing the
#                       login session. network-manager is listed explicitly:
#                       the netplan rewrite below sets renderer:
#                       NetworkManager, and a clone without NM has no network.
DESKTOP_FLAVOUR="${DESKTOP_FLAVOUR:-ubuntu}"
case "${DESKTOP_FLAVOUR}" in
  ubuntu)  DESKTOP_PACKAGES=(ubuntu-desktop-minimal) ;;
  xubuntu) DESKTOP_PACKAGES=(xubuntu-desktop-minimal lightdm network-manager) ;;
  *)
    echo "✘ Unknown DESKTOP_FLAVOUR '${DESKTOP_FLAVOUR}' (expected ubuntu or xubuntu)" >&2
    exit 1
    ;;
esac

echo "==> Installing desktop packages (${DESKTOP_FLAVOUR})..."
DEBIAN_FRONTEND=noninteractive apt-get "${APT_LOCK_WAIT[@]}" install -y \
  "${DESKTOP_PACKAGES[@]}" \
  open-vm-tools-desktop

if [[ "${DESKTOP_FLAVOUR}" == "xubuntu" ]]; then
  # LightDM is the only display manager installed, but make it explicit so a
  # later gdm3 pull-in can't silently take over the login screen. Boot to the
  # GUI: the server-minimal base doesn't guarantee graphical.target.
  echo "==> Setting LightDM as the default display manager..."
  echo "/usr/sbin/lightdm" > /etc/X11/default-display-manager
  echo "lightdm shared/default-x-display-manager select lightdm" | debconf-set-selections
  systemctl enable lightdm
  systemctl set-default graphical.target
fi

# Hold snap auto-refresh for 60 days so it does not race with the remaining
# Packer provisioners (vmtools.sh). This runs on the fully-booted system where
# snapd is available — it cannot be done in autoinstall late-commands because
# snapd is not installed until this script runs.
echo "==> Holding snap auto-refresh for 60 days..."
snap set system refresh.hold="$(date -u -d '+60 days' '+%Y-%m-%dT%H:%M:%S+00:00')" || true

# ── Clone-friendly netplan rewrite ────────────────────────────────────────────
# On 24.04 desktop, netplan + NetworkManager translate `match: driver: vmxnet3`
# (from the autoinstall network block) into an NM keyfile with the install-time
# MAC baked in by NM's `connection.mac-address` field. When the template is
# cloned, ens33 gets a fresh MAC, NM can't find a matching keyfile, reports
# the device as "unmanaged", and the link stays DOWN forever. Symptoms
# observed on cloned templates:
#   ens33  ethernet  unmanaged  --
#   [nmcli connection show]            (empty — no profiles)
#
# Replace the persisted netplan with two clone-friendly properties:
#   • renderer: NetworkManager — explicit; desktop default, removes ambiguity
#     with systemd-networkd which is also wanted at multi-user.target.
#   • match: name: "en*"       — match by predictable kernel name. Name is
#     hardware-version-stable on VMware (still ens33 / ens160 after clone),
#     so the resulting NM keyfile survives the MAC change.
#
# Why here, not in autoinstall late-commands:
#   late-commands running in subiquity have a kill-the-rest failure mode —
#   if any command fails, every subsequent late-command (including the SSH
#   password-auth + sudoers drop-ins we depend on) is skipped, and the
#   install reboots into a state where Packer can never connect. An earlier
#   attempt to do this rewrite via late-commands lost SSH on 22.04 + 26.04
#   server builds for exactly that reason. desktop.sh runs over an
#   established SSH connection where failure is bounded and visible.
#
# Why not run `netplan apply`:
#   The build VM is currently networked. Re-applying could disconnect Packer.
#   `netplan generate` is a static config check — it only re-renders the
#   backend config files in /run/* (tmpfs) without re-activating links.
#   On the clone's first boot, netplan generate runs again from scratch and
#   the new YAML takes effect cleanly.
# Subiquity uses one of two filenames for the persisted netplan config
# depending on installer version + source.id selection:
#   • /etc/netplan/50-cloud-init.yaml      (default ubuntu-server source)
#   • /etc/netplan/00-installer-config.yaml (ubuntu-server-minimal source)
# Pick whichever exists. Without this detection the rewrite silently no-ops
# when subiquity writes the file under the other name — a 2604-desktop
# smoke regression where the install-time-MAC-bound netplan from subiquity
# was never replaced and the clone failed with NM dhcp4 activation timeout
# was traced to exactly this filename mismatch.
NETPLAN_FILE=""
for candidate in /etc/netplan/50-cloud-init.yaml /etc/netplan/00-installer-config.yaml; do
  if [[ -f "${candidate}" ]]; then
    NETPLAN_FILE="${candidate}"
    break
  fi
done
if [[ -n "${NETPLAN_FILE}" ]]; then
  echo "==> Rewriting ${NETPLAN_FILE} for clone-safe NM + name-based match..."
  # Back up the subiquity-written original for forensics — the goss
  # validator can assert presence of the new file but the original is
  # useful when debugging why the rewrite was needed.
  cp -a "${NETPLAN_FILE}" "${NETPLAN_FILE}.subiquity-original"
  cat > "${NETPLAN_FILE}" <<'NETPLAN'
network:
  version: 2
  renderer: NetworkManager
  ethernets:
    primary:
      match:
        name: "en*"
      dhcp4: true
NETPLAN
  chmod 600 "${NETPLAN_FILE}"
  echo "==> Validating new netplan via 'netplan generate'..."
  if netplan generate 2>&1; then
    echo "    ✔ netplan generate succeeded — config is well-formed"
  else
    echo "    ✘ netplan generate FAILED — rolling back to original"
    mv "${NETPLAN_FILE}.subiquity-original" "${NETPLAN_FILE}"
    exit 1
  fi
else
  echo "==> No known netplan file (50-cloud-init.yaml / 00-installer-config.yaml) found — skipping clone-safe rewrite."
  echo "    (Unexpected on an Ubuntu desktop autoinstall; investigate if this fires.)"
fi

echo "==> desktop.sh complete."
