#!/usr/bin/env bash
# =============================================================================
# smoke-test-windows.sh
# Post-publish smoke test for a Packer-built Windows template.
#
# The Windows counterpart of smoke-test.sh: clones the newest template matching
# TEMPLATE_PATTERN, powers it on, waits for the clone to finish its first boot
# (sysprep specialize + OOBE + the SetupComplete first-boot script), then runs
# scripts/windows/validate.ps1 -Mode Clone inside it through VMware Tools guest
# operations as Administrator, and destroys the clone in an EXIT trap.
#
# Guest operations only: Windows has no SSH, and guest ops need no network
# path to the clone. They do need the runner to reach the ESXi hosts, so this
# does not work on VMware Cloud on AWS (see smoke-test.sh's ssh-direct mode).
#
# Required env:
#   GOVC_URL, GOVC_USERNAME, GOVC_PASSWORD, GOVC_DATACENTER
#   TEMPLATE_PATTERN        — glob for the template, e.g. "windows-server-2025-standard-*"
#   WINDOWS_ADMIN_PASSWORD  — Administrator password baked into the template
#                             (falls back to BUILD_PASSWORD, as the build does)
#
# Optional env:
#   GOVC_INSECURE           — default "false"
#   VSPHERE_FOLDER          — where to clone (default: "packer")
#   VSPHERE_CLUSTER / VSPHERE_HOST / VSPHERE_DATASTORE — clone placement
#   WINDOWS_TIMEZONE        — expected time zone ID (default: "GMT Standard Time")
#   SMOKE_TIMEOUT_SECONDS   — wait for first boot to finish (default 1500)
#   SMOKE_SCREENSHOT_DIR    — where failure screenshots go
#   CLONE_NAME              — override the generated clone name
# =============================================================================
set -euo pipefail

: "${GOVC_URL:?}"
: "${GOVC_USERNAME:?}"
: "${GOVC_PASSWORD:?}"
: "${GOVC_DATACENTER:?}"
: "${TEMPLATE_PATTERN:?Set TEMPLATE_PATTERN to a glob matching the template, e.g. windows-server-2025-standard-*}"

WINDOWS_ADMIN_PASSWORD="${WINDOWS_ADMIN_PASSWORD:-${BUILD_PASSWORD:-}}"
: "${WINDOWS_ADMIN_PASSWORD:?Set WINDOWS_ADMIN_PASSWORD (or BUILD_PASSWORD)}"

export GOVC_URL GOVC_USERNAME GOVC_PASSWORD GOVC_DATACENTER
export GOVC_INSECURE="${GOVC_INSECURE:-false}"

VSPHERE_FOLDER="${VSPHERE_FOLDER:-packer}"
WINDOWS_TIMEZONE="${WINDOWS_TIMEZONE:-GMT Standard Time}"
SMOKE_TIMEOUT_SECONDS="${SMOKE_TIMEOUT_SECONDS:-1500}"
SHOT_DIR="${SMOKE_SCREENSHOT_DIR:-./smoke-screenshots}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VALIDATE_PS1="${REPO_ROOT}/scripts/windows/validate.ps1"
[[ -f "${VALIDATE_PS1}" ]] || { echo "❌ validate.ps1 not found: ${VALIDATE_PS1}"; exit 1; }

POWERSHELL='C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'
GUEST_VALIDATE='C:\Windows\Temp\smoke-validate.ps1'

# ── Locate template ───────────────────────────────────────────────────────────
# Same approach as smoke-test.sh: newest match (zero-padded YYYYMMDD suffix,
# so reverse lexical order is newest first) whose config.template is true.
echo "==> Locating newest template matching '${TEMPLATE_PATTERN}'..."
matches=$(govc find "/${GOVC_DATACENTER}" -type m -name "${TEMPLATE_PATTERN}" 2>/dev/null || true)
template=""
while IFS= read -r p; do
  [[ -z "${p}" ]] && continue
  if [[ "$(govc object.collect -s "${p}" config.template 2>/dev/null || true)" == "true" ]]; then
    template="${p}"
    break
  fi
done < <(printf '%s\n' "${matches}" | sed '/^$/d' | sort -r)
if [[ -z "${template}" ]]; then
  echo "❌ No template (config.template=true) matches ${TEMPLATE_PATTERN}."
  echo "   Check the upstream build job."
  exit 1
fi
echo "    template: ${template}"

CLONE_NAME="${CLONE_NAME:-smoke-$(basename "${template}")-${GITHUB_RUN_ID:-$(date +%s)}}"
guest_auth=(-l "Administrator:${WINDOWS_ADMIN_PASSWORD}" -vm "${CLONE_NAME}")

screenshot() {
  mkdir -p "${SHOT_DIR}" 2>/dev/null || true
  local path="${SHOT_DIR}/${CLONE_NAME}${1:+-$1}.png"
  if govc vm.console -capture "${path}" "${CLONE_NAME}" 2>/dev/null; then
    echo "    screenshot: ${path}"
  else
    echo "    (screenshot failed)"
  fi
}

cleanup() {
  local rc=$?
  if [[ ${rc} -ne 0 ]]; then
    echo ""
    echo "==> Smoke failed (rc=${rc}). Diagnostics:"
    for prop in guest.toolsRunningStatus guest.guestState guest.hostName guest.ipAddress; do
      printf "   %-28s %s\n" "${prop}" "$(govc object.collect -s "${CLONE_NAME}" "${prop}" 2>/dev/null || echo '(n/a)')"
    done
    printf '%s\n' '   first-boot log (C:\Windows\Setup\Scripts\firstboot.log):'
    govc guest.run "${guest_auth[@]}" "${POWERSHELL}" -NoProfile -Command \
      "Get-Content -Tail 40 C:\\Windows\\Setup\\Scripts\\firstboot.log" 2>&1 | sed 's/^/     /' \
      || echo "     (unavailable)"
    echo "   Windows Setup errors (setuperr.log):"
    govc guest.run "${guest_auth[@]}" "${POWERSHELL}" -NoProfile -Command \
      "Get-Content -Tail 20 C:\\Windows\\Panther\\setuperr.log" 2>&1 | sed 's/^/     /' \
      || echo "     (unavailable)"
    screenshot
  fi
  echo "==> Destroying ${CLONE_NAME}"
  govc vm.power -off=true -force=true "${CLONE_NAME}" 2>/dev/null || true
  govc vm.destroy "${CLONE_NAME}" 2>/dev/null || true
  return ${rc}
}
trap cleanup EXIT

# ── Clone and boot ────────────────────────────────────────────────────────────
clone_args=()
if [[ -n "${VSPHERE_HOST:-}" ]]; then
  clone_args+=(-host "${VSPHERE_HOST}")
elif [[ -n "${VSPHERE_CLUSTER:-}" ]]; then
  clone_args+=(-pool "${VSPHERE_CLUSTER}/Resources")
fi
[[ -n "${VSPHERE_FOLDER}" ]] && clone_args+=(-folder "${VSPHERE_FOLDER}")
[[ -n "${VSPHERE_DATASTORE:-}" ]] && clone_args+=(-ds "${VSPHERE_DATASTORE}")

# The find above returns absolute paths; this fallback keeps vm.clone working
# if a relative ./vm/... path (from `govc find .`) ever reaches here.
if [[ "${template}" == /* ]]; then
  template_src="${template}"
else
  template_src="/${GOVC_DATACENTER}/${template#./}"
fi

echo "==> Cloning ${template_src} -> ${CLONE_NAME}"
govc vm.clone -on=false -vm "${template_src}" "${clone_args[@]}" "${CLONE_NAME}"
govc vm.power -on=true "${CLONE_NAME}"

# ── Wait for first boot to finish ─────────────────────────────────────────────
# A sysprepped clone boots through specialize, reboots, runs OOBE and then
# SetupComplete.cmd (our first-boot script), which drops a marker file when
# it's done. Guest ops start answering partway through, so poll for the
# marker rather than for Tools alone.
echo "==> Waiting up to ${SMOKE_TIMEOUT_SECONDS}s for the clone's first boot to finish..."
deadline=$(( $(date +%s) + SMOKE_TIMEOUT_SECONDS ))
midpoint=$(( $(date +%s) + SMOKE_TIMEOUT_SECONDS / 2 ))
mid_shot=false
ready=false
while [[ $(date +%s) -lt ${deadline} ]]; do
  if govc guest.run "${guest_auth[@]}" "${POWERSHELL}" -NoProfile -Command \
      "if (Test-Path C:\\ProgramData\\Packer\\firstboot.done) { exit 0 } else { exit 1 }" >/dev/null 2>&1; then
    ready=true
    break
  fi
  if [[ "${mid_shot}" == false && $(date +%s) -gt ${midpoint} ]]; then
    echo "    still waiting at the halfway mark:"
    screenshot midwait
    mid_shot=true
  fi
  sleep 20
done
if [[ "${ready}" != true ]]; then
  printf '%s\n' "❌ First boot did not finish within ${SMOKE_TIMEOUT_SECONDS}s (no C:\ProgramData\Packer\firstboot.done)"
  exit 1
fi
echo "    first boot finished"

# ── Validate ──────────────────────────────────────────────────────────────────
echo "==> Running validate.ps1 -Mode Clone in the clone"
govc guest.upload "${guest_auth[@]}" -f "${VALIDATE_PS1}" "${GUEST_VALIDATE}"
rc=0
# The time zone goes in the environment: guest.run joins its arguments into
# one command line, so a value with spaces wouldn't survive as an argument.
govc guest.run "${guest_auth[@]}" -e "EXPECTED_TIMEZONE=${WINDOWS_TIMEZONE}" \
  "${POWERSHELL}" -NoProfile -ExecutionPolicy Bypass -File "${GUEST_VALIDATE}" -Mode Clone || rc=$?
if [[ ${rc} -ne 0 ]]; then
  echo "❌ Clone validation failed (exit ${rc})"
  exit 1
fi
echo "✅ Smoke test passed for $(basename "${template}")"
