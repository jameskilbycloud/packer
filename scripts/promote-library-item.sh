#!/usr/bin/env bash
# =============================================================================
# promote-library-item.sh
# Promote a smoke-tested template's Content Library item to its live name.
#
# Packer publishes each template to "<item>-candidate" (CI sets
# vsphere_template_library_item_suffix = "-candidate"). Only after the smoke
# test passes does this script swap it in:
#
#   1. delete  <item>-previous            (if present; last rollback copy)
#   2. rename  <item>           → <item>-previous   (if present)
#   3. rename  <item>-candidate → <item>
#
# If step 3 fails, step 2 is undone so <item> keeps serving the old build.
# A smoke failure never reaches this script, so the live <item> is never
# replaced by an untested build; the failed candidate stays in the library
# for inspection and the next build overwrites it.
#
# <item>-previous is kept as a one-deep rollback. To roll back by hand:
#   govc library.update -n <item>-bad      /<lib>/<item>
#   govc library.update -n <item>          /<lib>/<item>-previous
#
# Required env:
#   GOVC_URL, GOVC_USERNAME, GOVC_PASSWORD, GOVC_DATACENTER
#   LIBRARY   — Content Library name (e.g. Packer-ISOs)
#   ITEM      — live item name (e.g. ubuntu-2404-server)
# Optional env:
#   GOVC_INSECURE    — default "false"
#   CANDIDATE_SUFFIX — default "-candidate"; must match the Packer variable
#   PREVIOUS_SUFFIX  — default "-previous"
# =============================================================================
set -euo pipefail

: "${LIBRARY:?Set LIBRARY}"
: "${ITEM:?Set ITEM}"
CANDIDATE_SUFFIX="${CANDIDATE_SUFFIX:--candidate}"
PREVIOUS_SUFFIX="${PREVIOUS_SUFFIX:--previous}"
export GOVC_INSECURE="${GOVC_INSECURE:-false}"

live="/${LIBRARY}/${ITEM}"
cand="${live}${CANDIDATE_SUFFIX}"
prev="${live}${PREVIOUS_SUFFIX}"

# `govc library.info` / `library.ls` exit 0 for a missing item, so existence
# is decided by whether `library.ls` prints the path back.
exists() { [[ -n "$(govc library.ls "$1" 2>/dev/null)" ]]; }

echo "==> Promoting ${cand} → ${live}"

# No candidate means this run published nothing for this template: either the
# build leg failed (the run is already red) or library publishing is disabled
# (vsphere_template_content_library = ""). Either way the live item must stay
# untouched, which is exactly what doing nothing achieves. The build job
# clears stale candidates before Packer runs, so a candidate that IS present
# was published by this run.
if ! exists "${cand}"; then
  echo "⚠️  No candidate ${cand} — this run published nothing for ${ITEM}; live item left as-is."
  exit 0
fi

if exists "${prev}"; then
  echo "==> Removing old rollback copy ${prev}"
  govc library.rm "${prev}"
fi

had_live=false
if exists "${live}"; then
  had_live=true
  echo "==> Keeping current ${live} as ${prev}"
  govc library.update -n "${ITEM}${PREVIOUS_SUFFIX}" "${live}"
fi

if ! govc library.update -n "${ITEM}" "${cand}"; then
  echo "❌ Could not rename ${cand} → ${live}." >&2
  if [[ "${had_live}" == "true" ]]; then
    echo "   Restoring ${prev} → ${live} so the old build keeps serving." >&2
    govc library.update -n "${ITEM}" "${prev}" \
      || echo "❌ Restore failed too — rename ${prev} back to ${ITEM} by hand." >&2
  fi
  exit 1
fi

echo "✔  ${live} now serves the smoke-tested build:"
govc library.info "${live}" | grep -E 'Description' | sed 's/^ */    /' || true
