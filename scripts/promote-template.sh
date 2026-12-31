#!/usr/bin/env bash
# =============================================================================
# promote-template.sh
# Give a smoke-tested candidate template its real name.
#
# In CI, Packer builds "candidate-ubuntu-<ver>-<role>-<date>" (Packer variable
# vm_name_prefix). The candidate prefix keeps an untested build away from
# anything that clones "the newest ubuntu-2404-server-*": no glob a consumer
# would write matches it. Only after the smoke test passes does this script:
#
#   1. find the newest candidate template matching TEMPLATE_PATTERN
#   2. if a template already has the real name in the same folder (an earlier
#      build from the same day), rename it aside to <name>-replaced-r<RUN>
#   3. rename the candidate to the real name (on failure, undo step 2)
#   4. destroy the replaced template from step 2
#
# Step 2 is why a same-day rebuild can't lose the day's tested template: the
# old one is only removed once the new one has passed smoke and taken over
# the name. prune-templates.sh then enforces retention on the real names.
#
# Required env:
#   GOVC_URL, GOVC_USERNAME, GOVC_PASSWORD, GOVC_DATACENTER
#   TEMPLATE_PATTERN  — candidate glob, e.g. "candidate-ubuntu-2404-server-*"
#   RUN_NUMBER        — GitHub Actions run number (for the replaced name)
# Optional env:
#   GOVC_INSECURE     — default "false"
#   CANDIDATE_PREFIX  — default "candidate-"; must match the Packer variable
#   QUARANTINE_FOLDER — folder to ignore (default: quarantine)
# =============================================================================
set -euo pipefail

: "${GOVC_DATACENTER:?Set GOVC_DATACENTER}"
: "${TEMPLATE_PATTERN:?Set TEMPLATE_PATTERN to the candidate glob}"
: "${RUN_NUMBER:?Set RUN_NUMBER}"
CANDIDATE_PREFIX="${CANDIDATE_PREFIX:-candidate-}"
QUARANTINE_FOLDER="${QUARANTINE_FOLDER:-quarantine}"
export GOVC_INSECURE="${GOVC_INSECURE:-false}"

is_template() { [[ "$(govc object.collect -s "$1" config.template 2>/dev/null || true)" == "true" ]]; }
exists() { govc object.collect -s "$1" config.template >/dev/null 2>&1; }

# ── 1. Newest candidate template ──────────────────────────────────────────────
# Same selection as smoke-test.sh (newest-first, first real template), so this
# promotes exactly the template smoke just tested.
echo "==> Locating newest candidate template matching '${TEMPLATE_PATTERN}'..."
candidate=""
matches=$(govc find "/${GOVC_DATACENTER}" -type m -name "${TEMPLATE_PATTERN}" 2>/dev/null || true)
while IFS= read -r p; do
  [[ -z "${p}" ]] && continue
  case "${p}" in */${QUARANTINE_FOLDER}/*) continue ;; esac
  if is_template "${p}"; then candidate="${p}"; break; fi
done < <(printf '%s\n' "${matches}" | sed '/^$/d' | sort -r)

if [[ -z "${candidate}" ]]; then
  echo "❌ No candidate template matches '${TEMPLATE_PATTERN}'." >&2
  exit 1
fi

cand_name="${candidate##*/}"
folder="${candidate%/*}"
final_name="${cand_name#"${CANDIDATE_PREFIX}"}"
if [[ "${final_name}" == "${cand_name}" ]]; then
  echo "❌ ${cand_name} does not start with '${CANDIDATE_PREFIX}'; refusing to rename it." >&2
  exit 1
fi
final="${folder}/${final_name}"
echo "    candidate: ${candidate}"
echo "    promote to: ${final}"

# ── 2. Move a same-day template aside ─────────────────────────────────────────
replaced=""
if exists "${final}"; then
  if ! is_template "${final}"; then
    echo "❌ ${final} exists and is not a template; leaving everything as-is." >&2
    exit 1
  fi
  replaced_name="${final_name}-replaced-r${RUN_NUMBER}"
  echo "==> ${final_name} already exists (earlier build today); renaming it to ${replaced_name}"
  govc object.rename "${final}" "${replaced_name}"
  replaced="${folder}/${replaced_name}"
fi

# ── 3. Candidate takes the real name ──────────────────────────────────────────
if ! govc object.rename "${candidate}" "${final_name}"; then
  echo "❌ Could not rename ${candidate} → ${final_name}." >&2
  if [[ -n "${replaced}" ]]; then
    echo "   Restoring ${replaced} → ${final_name}." >&2
    govc object.rename "${replaced}" "${final_name}" \
      || echo "❌ Restore failed too — rename ${replaced} back to ${final_name} by hand." >&2
  fi
  exit 1
fi
echo "✔  ${final} is the smoke-tested build."

# ── 4. Drop the replaced template ─────────────────────────────────────────────
if [[ -n "${replaced}" ]]; then
  if govc vm.destroy "${replaced}"; then
    echo "✔  Destroyed the replaced same-day template ${replaced}."
  else
    echo "⚠️  Could not destroy ${replaced}; remove it by hand (it is not pruned automatically)." >&2
  fi
fi
