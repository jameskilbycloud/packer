#!/usr/bin/env bash
# =============================================================================
# destroy-build-vms.sh
# Destroy the half-built VM(s) a failed, cancelled or retried build left
# behind, and nothing else.
#
# The build runs with -on-error=abort (so the screenshot step can see the
# failed VM), and cancelling a run skips Packer's own cleanup too, so the
# workflow cleans up after Packer. Called from two places:
#   - build-templates.yml "Destroy orphaned VM" (failure or cancellation)
#   - packer-build-retry.sh, before a retry, so the next attempt does not
#     collide on vm_name
#
# NAME_PATTERN also matches every retained and quarantined template for this
# version, plus any template a sibling source finished in the same run. A VM
# is destroyed ONLY when vCenter positively reports config.template=false; an
# empty or unexpected answer means "leave it".
#
# Uses `govc object.collect -s <path> config.template`, not `vm.info -json`:
# govc 0.37+ emits lowerCamel JSON, so parsing "VirtualMachines" / "Template"
# read every template as a non-template and destroyed them all.
#
# Required env:
#   GOVC_URL, GOVC_USERNAME, GOVC_PASSWORD, GOVC_DATACENTER
#   NAME_PATTERN  — glob passed to `govc find -name`, e.g. "ubuntu-2404-server-*"
# Optional env:
#   GOVC_INSECURE — default "false"
#   LOG_PREFIX    — prefix for each output line (default "  ")
# =============================================================================
set -euo pipefail

: "${GOVC_DATACENTER:?Set GOVC_DATACENTER}"
: "${NAME_PATTERN:?Set NAME_PATTERN to the build VM-name glob}"
export GOVC_INSECURE="${GOVC_INSECURE:-false}"
LOG_PREFIX="${LOG_PREFIX:-  }"

echo "${LOG_PREFIX}Searching for build VMs matching: ${NAME_PATTERN}"
vms=$(govc find "/${GOVC_DATACENTER}" -type m -name "${NAME_PATTERN}" 2>/dev/null || true)
if [[ -z "${vms}" ]]; then
  echo "${LOG_PREFIX}No VMs found matching '${NAME_PATTERN}' — nothing to clean up."
  exit 0
fi

destroyed=0
while IFS= read -r vm_path; do
  [[ -z "${vm_path}" ]] && continue
  is_template=$(govc object.collect -s "${vm_path}" config.template 2>/dev/null || echo "")
  if [[ "${is_template}" != "false" ]]; then
    echo "${LOG_PREFIX}Keeping (config.template=${is_template:-unknown}): ${vm_path}"
    continue
  fi
  echo "${LOG_PREFIX}Powering off and destroying: ${vm_path}"
  govc vm.power -off=true -force=true "${vm_path}" 2>/dev/null || true
  if govc vm.destroy "${vm_path}"; then
    echo "${LOG_PREFIX}✔ Destroyed: ${vm_path}"
    destroyed=$((destroyed + 1))
  else
    echo "${LOG_PREFIX}✘ destroy failed for ${vm_path}" >&2
  fi
done <<< "${vms}"

echo "${LOG_PREFIX}Destroyed ${destroyed} build VM(s)."
