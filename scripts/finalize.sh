#!/usr/bin/env bash
# =============================================================================
# finalize.sh — Strip build-only security knobs before template conversion.
#
# Runs as a provisioner step BEFORE goss-validate.sh so the goss spec can
# assert the post-finalize state — i.e. exactly what clones see. After this
# script the only remaining Packer step is `shutdown_command`.
#
# What's removed:
#   /etc/sudoers.d/90-packer-${BUILD_USERNAME}
#     The NOPASSWD entry granted by autoinstall late-commands. Without it,
#     `sudo` on a clone prompts for the build user's password (which is
#     still set, via build_password_encrypted) — exactly what an
#     unprivileged workstation user would expect.
#
#   /etc/ssh/sshd_config.d/10-packer-pwauth.conf
#     The drop-in that overrides Ubuntu's default
#     `PasswordAuthentication no`. Removing it lets the distro default
#     win again, so cloned VMs accept SSH only via public-key auth (which
#     consumers should set up via cloud-init alternatives, ssh-import-id,
#     or whatever their config-management tool provides).
#
# What's NOT changed:
#   The build user, the user's password, SSH host keys (already wiped;
#   regenerated on first boot), the build-info JSON snapshots in /var/log,
#   and the UFW mask. UFW remains masked because re-enabling it
#   pre-clone risks blocking SSH on the first boot of fresh clones; that
#   policy is the responsibility of post-clone configuration management.
#
# What about shutdown_command:
#   The source block's shutdown_command is
#     `echo '${var.build_password}' | sudo -S shutdown -P now`
#   It still works after finalize: removing the NOPASSWD entry doesn't
#   delete the user's password, and `sudo -S` reads the password from
#   stdin. So the shutdown step has no dependency on the knobs we just
#   removed.
# =============================================================================
set -euo pipefail

BUILD_USERNAME="${BUILD_USERNAME:?BUILD_USERNAME must be set}"

sudoers_file="/etc/sudoers.d/90-packer-${BUILD_USERNAME}"
pwauth_file="/etc/ssh/sshd_config.d/10-packer-pwauth.conf"

echo "==> Removing passwordless sudo entry: ${sudoers_file}"
rm -f "${sudoers_file}"

echo "==> Removing SSH PasswordAuthentication build-time drop-in: ${pwauth_file}"
rm -f "${pwauth_file}"

# We are only DELETING drop-in files, not editing sshd_config — there is no
# syntax to break, so a parse-test isn't needed. Calling `sshd -t` here also
# fails the build because setup.sh already wiped /etc/ssh/ssh_host_*: sshd
# refuses to validate without host keys present ("sshd: no hostkeys
# available -- exiting"), which is the desired template state because
# ssh-host-keygen.service regenerates them on first boot of each clone.
# So no verification step here.

# ── Template hygiene ─────────────────────────────────────────────────────────
# Without this every clone inherits the build's login records, logs and shell
# history. Mirrors the `clean` role in vmware/packer-examples-for-vsphere.
#
# Kept deliberately:
#   /var/log/packer-build-info.json, /var/log/packer-package-list.txt
#     — provenance snapshots asserted by goss and read on clones.
#   /var/lib/cloud (cloud-init instance state)
#     — `cloud-init clean` would make every clone run cloud-init's
#       per-instance modules again (default-user creation, SSH host-key
#       deletion racing our regen service, hostname), a behaviour change with
#       datasource_list: [None]. Only cloud-init's LOGS are removed here.
#
# Runs before goss, so the goss SSH session and the shutdown add a handful of
# fresh wtmp/journal lines after this point; that is unavoidable and harmless.
echo "==> Clearing login records (truncated, not deleted — tools expect the files)..."
for f in /var/log/wtmp /var/log/btmp /var/log/lastlog; do
  if [[ -f "${f}" ]]; then : > "${f}"; fi
done
# Ubuntu 24.04+ moved lastlog to lastlog2's SQLite DB.
rm -f /var/lib/lastlog/lastlog2.db

echo "==> Removing build-time logs..."
rm -f /var/log/auth.log* /var/log/syslog* /var/log/kern.log* \
      /var/log/dpkg.log* /var/log/faillog /var/log/audit/audit.log* \
      /var/log/cloud-init.log /var/log/cloud-init-output.log
# Rotated/compressed leftovers anywhere under /var/log.
find /var/log -type f \( -name '*.gz' -o -name '*.[0-9]' -o -name '*.old' \) -delete || true

echo "==> Flushing the systemd journal..."
if command -v journalctl >/dev/null 2>&1; then
  journalctl --rotate >/dev/null 2>&1 || true
  journalctl --vacuum-time=1s >/dev/null 2>&1 || true
fi

echo "==> Removing shell history..."
rm -f /root/.bash_history
if build_home=$(getent passwd "${BUILD_USERNAME}" | cut -d: -f6) && [[ -n "${build_home}" ]]; then
  rm -f "${build_home}/.bash_history"
fi

echo "==> Emptying /tmp and /var/tmp..."
# Packer's own uploaded provisioner script (this file) lives in /tmp; unlinking
# it while bash is reading it is safe — the open file descriptor keeps it alive.
# systemd-private-* are the live PrivateTmp mounts of running services; leave
# them to systemd, which recreates them on every boot anyway.
find /tmp /var/tmp -mindepth 1 -maxdepth 1 ! -name 'systemd-private-*' \
  -exec rm -rf {} + 2>/dev/null || true

echo "==> finalize.sh complete. Template will convert with build-only knobs removed."
