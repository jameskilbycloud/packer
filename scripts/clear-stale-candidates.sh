#!/usr/bin/env bash
# =============================================================================
# clear-stale-candidates.sh
# Remove candidates left over from an earlier run, before Packer builds: both
# Content Library items ("<item>-candidate") and inventory templates / VMs
# ("candidate-<name>").
#
# Packer publishes to "ubuntu-<label>-candidate"; the smoke job promotes it to
# the live name only if smoke passes. A candidate left over from an earlier
# failed or cancelled smoke must not survive into this run: if this build then
# failed before publishing, smoke could pass against an older template and
# promote the stale (untested) candidate. Removing them here means any
# candidate the smoke job sees was published by THIS run.
#
# The same goes for candidate inventory templates: one left by a run whose
# smoke was cancelled is untested, and smoke-test.sh picks the newest
# candidate, so it must not be there to be picked. (A candidate that FAILED
# smoke has already been renamed into the quarantine folder without the
# prefix, so it is not matched here.) Every match is destroyed, template or
# not: by definition nothing has tested it, and runs are serialised by the
# workflow's concurrency group, so none of them belongs to a build in flight.
#
# Required env:
#   GOVC_URL, GOVC_USERNAME, GOVC_PASSWORD, GOVC_DATACENTER
#   LIBRARY  — Content Library name
#   VM_GLOB  — the build's VM-name glob, e.g. "ubuntu-2404-*" (combined) or
#              "ubuntu-2404-server-*" (single); the trailing "-*" is stripped
#              to get the library item prefix.
# Optional env:
#   GOVC_INSECURE    — default "false"
#   CANDIDATE_SUFFIX — default "-candidate"; must match the Packer variable
#                      vsphere_template_library_item_suffix
#   CANDIDATE_PREFIX — default "candidate-"; must match the Packer variable
#                      vm_name_prefix. Set to "" to skip the inventory pass.
#   QUARANTINE_FOLDER — folder to ignore (default: quarantine)
# =============================================================================
set -euo pipefail

: "${LIBRARY:?Set LIBRARY}"
: "${VM_GLOB:?Set VM_GLOB}"
: "${GOVC_DATACENTER:?Set GOVC_DATACENTER}"
CANDIDATE_SUFFIX="${CANDIDATE_SUFFIX:--candidate}"
CANDIDATE_PREFIX="${CANDIDATE_PREFIX-candidate-}"
QUARANTINE_FOLDER="${QUARANTINE_FOLDER:-quarantine}"
export GOVC_INSECURE="${GOVC_INSECURE:-false}"

# ── Content Library items ─────────────────────────────────────────────────────
prefix="${VM_GLOB%-\*}"
stale=$(govc library.ls "/${LIBRARY}/${prefix}*${CANDIDATE_SUFFIX}" 2>/dev/null || true)
if [[ -z "${stale}" ]]; then
  echo "No stale library candidates for ${prefix}."
else
  while IFS= read -r item; do
    [[ -z "${item}" ]] && continue
    echo "==> Removing stale library candidate ${item}"
    govc library.rm "${item}"
  done <<< "${stale}"
fi

# ── Inventory templates / VMs ─────────────────────────────────────────────────
[[ -z "${CANDIDATE_PREFIX}" ]] && exit 0
pattern="${CANDIDATE_PREFIX}${VM_GLOB}"
vms=$(govc find "/${GOVC_DATACENTER}" -type m -name "${pattern}" 2>/dev/null || true)
if [[ -z "${vms}" ]]; then
  echo "No stale candidate templates matching ${pattern}."
  exit 0
fi
while IFS= read -r vm_path; do
  [[ -z "${vm_path}" ]] && continue
  case "${vm_path}" in */${QUARANTINE_FOLDER}/*) continue ;; esac
  echo "==> Destroying stale candidate ${vm_path}"
  govc vm.power -off=true -force=true "${vm_path}" 2>/dev/null || true
  govc vm.destroy "${vm_path}"
done <<< "${vms}"
