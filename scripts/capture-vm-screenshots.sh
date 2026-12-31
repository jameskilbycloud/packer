#!/usr/bin/env bash
# =============================================================================
# capture-vm-screenshots.sh
# Grab a console screenshot of every non-template VM matching NAME_PATTERN.
#
# Runs on build failure or cancellation, BEFORE destroy-build-vms.sh, while the
# failed VM is still alive. The diagnostic poller says what state the VM is in
# (CPU / memory / IP / boot time) but not what is on screen; a screenshot of a
# stuck install shows whether it is a subiquity error dialog, a kernel panic,
# a GRUB rescue prompt, or an installer waiting for something.
#
# `govc vm.console -capture` opens a WebMKS console connection and grabs one
# frame as PNG without disturbing the guest. A screenshot failure is logged,
# never fatal: this step is diagnostics only.
#
# Required env:
#   GOVC_URL, GOVC_USERNAME, GOVC_PASSWORD, GOVC_DATACENTER
#   NAME_PATTERN  — glob passed to `govc find -name`
#   SHOT_DIR      — directory to write PNGs (and per-VM .stderr) into
# Optional env:
#   GOVC_INSECURE — default "false"
# =============================================================================
set -euo pipefail

: "${GOVC_DATACENTER:?Set GOVC_DATACENTER}"
: "${NAME_PATTERN:?Set NAME_PATTERN to the build VM-name glob}"
: "${SHOT_DIR:?Set SHOT_DIR}"
export GOVC_INSECURE="${GOVC_INSECURE:-false}"

mkdir -p "${SHOT_DIR}"
echo "Searching for non-template VMs matching: ${NAME_PATTERN}"

vms=$(govc find "/${GOVC_DATACENTER}" -type m -name "${NAME_PATTERN}" 2>/dev/null || true)
if [[ -z "${vms}" ]]; then
  echo "No VMs found — nothing to screenshot."
  exit 0
fi

# Same config.template check as destroy-build-vms.sh: only a VM vCenter
# reports as false is a build VM. Templates have no console to capture.
ts=$(date -u +%Y%m%dT%H%M%SZ)
while IFS= read -r vm_path; do
  [[ -z "${vm_path}" ]] && continue
  is_template=$(govc object.collect -s "${vm_path}" config.template 2>/dev/null || echo "")
  if [[ "${is_template}" != "false" ]]; then
    echo "  Skipping (config.template=${is_template:-unknown}): ${vm_path}"
    continue
  fi
  safe=$(echo "${vm_path}" | sed 's|/|_|g; s|^_||')
  out="${SHOT_DIR}/${ts}_${safe}.png"
  echo "  Capturing screenshot: ${vm_path} → ${out}"
  if govc vm.console -capture "${out}" "${vm_path}" 2> "${SHOT_DIR}/${ts}_${safe}.stderr"; then
    size=$(wc -c < "${out}" 2>/dev/null | tr -d ' ' || echo "?")
    echo "    ✔ ${out} (${size} bytes)"
  else
    echo "    ✘ screenshot failed — see ${SHOT_DIR}/${ts}_${safe}.stderr"
  fi
done <<< "${vms}"

ls -la "${SHOT_DIR}/" || true
