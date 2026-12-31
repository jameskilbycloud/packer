#!/usr/bin/env bash
# =============================================================================
# clear-stale-candidates.sh
# Remove Content Library candidates left over from an earlier run, before
# Packer builds.
#
# Packer publishes to "ubuntu-<label>-candidate"; the smoke job promotes it to
# the live name only if smoke passes. A candidate left over from an earlier
# failed or cancelled smoke must not survive into this run: if this build then
# failed before publishing, smoke could pass against an older template and
# promote the stale (untested) candidate. Removing them here means any
# candidate the smoke job sees was published by THIS run.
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
# =============================================================================
set -euo pipefail

: "${LIBRARY:?Set LIBRARY}"
: "${VM_GLOB:?Set VM_GLOB}"
CANDIDATE_SUFFIX="${CANDIDATE_SUFFIX:--candidate}"
export GOVC_INSECURE="${GOVC_INSECURE:-false}"

prefix="${VM_GLOB%-\*}"
stale=$(govc library.ls "/${LIBRARY}/${prefix}*${CANDIDATE_SUFFIX}" 2>/dev/null || true)
if [[ -z "${stale}" ]]; then
  echo "No stale candidates for ${prefix}."
  exit 0
fi
while IFS= read -r item; do
  [[ -z "${item}" ]] && continue
  echo "==> Removing stale candidate ${item}"
  govc library.rm "${item}"
done <<< "${stale}"
