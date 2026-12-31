#!/usr/bin/env bash
# =============================================================================
# check-tool-updates.sh
# Find pinned tool versions that have a newer release. Covers what Dependabot
# can't: Dependabot already bumps the GitHub Actions (.github/dependabot.yml),
# but has no support for the Packer plugin block or pre-commit hook revs.
#
#   plugin   — the vsphere plugin's `version = "~> X.Y.Z"` in packer.pkr.hcl.
#              `~>` already adopts patch releases, so drift means a newer
#              MINOR or MAJOR (e.g. ~> 2.3.0 while 2.5.1 is out). --apply
#              rewrites the pin to `~> <major>.<minor>.0` of the latest.
#   hooks    — every `rev:` of a GitHub-hosted repo in .pre-commit-config.yaml,
#              against that repo's newest version tag. --apply rewrites them.
#   runner   — packer and govc installed on this machine, against their latest
#              releases. Report only: the runner is provisioned by hand (see
#              docs/operations.md → Setting up the runner), not from the repo.
#
# Usage:
#   check-tool-updates.sh            # report; exit 0
#   check-tool-updates.sh --apply    # also rewrite the plugin pin and hook revs
#
# In GitHub Actions it writes to $GITHUB_OUTPUT:
#   drift=true|false          — plugin or hooks are behind (a PR is warranted)
#   summary=<markdown>        — one bullet per bump
#   runner_drift=true|false   — packer / govc on the runner are behind
#   runner_summary=<markdown>
#
# Needs curl and git. GITHUB_TOKEN, if set, is sent to api.github.com to
# avoid the anonymous rate limit.
# =============================================================================
set -euo pipefail

REPO_ROOT="${REPO_ROOT:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}"

# ── Version helpers ───────────────────────────────────────────────────────────
# Strip a leading "v" so v2.5.1 and 2.5.1 compare equal.
bare() { echo "${1#v}"; }

# version_lt A B → true when A sorts before B (sort -V, leading v ignored).
version_lt() {
  local a b
  a=$(bare "$1"); b=$(bare "$2")
  [[ "${a}" != "${b}" && "$(printf '%s\n%s\n' "${a}" "${b}" | sort -V | head -1)" == "${a}" ]]
}

# latest_tag <git-url> → newest plain release tag (no -rc / -beta). The tests
# replace this function.
latest_tag() {
  git ls-remote --tags --refs "$1" 2>/dev/null \
    | sed 's|.*refs/tags/||' \
    | grep -E '^v?[0-9]+(\.[0-9]+)*$' \
    | sort -V | tail -1
}

# latest_release <owner/repo> → tag of the GitHub "latest" release.
latest_release() {
  local auth=()
  [[ -n "${GITHUB_TOKEN:-}" ]] && auth=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
  curl -fsSL "${auth[@]}" "https://api.github.com/repos/$1/releases/latest" \
    | grep '"tag_name"' | head -1 | cut -d'"' -f4
}

latest_packer() {
  curl -fsSL https://api.releases.hashicorp.com/v1/releases/packer/latest \
    | grep -o '"version":"[^"]*"' | head -1 | cut -d'"' -f4
}

# ── Checks ────────────────────────────────────────────────────────────────────
# Each check appends one markdown bullet per bump to the named array.
SUMMARY=()
RUNNER_SUMMARY=()

check_plugin() {
  local apply="$1" file="${REPO_ROOT}/packer.pkr.hcl" pin latest pin_mm latest_mm new
  # The `version = "~> X.Y.Z"` line inside the vsphere block (the first
  # `~>` line; required_version uses `>=`).
  pin=$(grep -oE 'version *= *"~> *[0-9]+\.[0-9]+\.[0-9]+"' "${file}" | head -1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' || true)
  if [[ -z "${pin}" ]]; then
    echo "⚠️  No '~> X.Y.Z' vsphere plugin pin found in packer.pkr.hcl — skipping." >&2
    return 0
  fi
  latest=$(bare "$(latest_release vmware/packer-plugin-vsphere || true)")
  if [[ -z "${latest}" ]]; then
    echo "⚠️  Could not resolve the latest vsphere plugin release — skipping." >&2
    return 0
  fi
  pin_mm="${pin%.*}"; latest_mm="${latest%.*}"
  if version_lt "${pin_mm}" "${latest_mm}"; then
    new="${latest_mm}.0"
    echo "plugin: vsphere ~> ${pin} → ~> ${new} (latest ${latest})"
    SUMMARY+=("- Packer vsphere plugin: \`~> ${pin}\` → \`~> ${new}\` (latest v${latest}; [release notes](https://github.com/vmware/packer-plugin-vsphere/releases/tag/v${latest}))")
    if [[ "${apply}" == "true" ]]; then
      sed -i.bak -E "s/(version *= *\"~> *)${pin//./\\.}\"/\1${new}\"/" "${file}" && rm -f "${file}.bak"
    fi
  else
    echo "plugin: vsphere ~> ${pin} is current (latest ${latest})"
  fi
}

check_hooks() {
  local apply="$1" file="${REPO_ROOT}/.pre-commit-config.yaml" repo="" line rev latest content
  # Loop over a snapshot: --apply rewrites the file inside the loop.
  content=$(<"${file}")
  while IFS= read -r line; do
    if [[ "${line}" =~ repo:\ *(https://github\.com/[^[:space:]]+) ]]; then
      repo="${BASH_REMATCH[1]}"
      continue
    fi
    [[ -n "${repo}" && "${line}" =~ ^[[:space:]]*rev:\ *([^[:space:]#]+) ]] || continue
    rev="${BASH_REMATCH[1]}"
    latest=$(latest_tag "${repo}" || true)
    if [[ -z "${latest}" ]]; then
      echo "⚠️  Could not list tags for ${repo} — skipping." >&2
    elif version_lt "${rev}" "${latest}"; then
      echo "hooks: ${repo##*/} ${rev} → ${latest}"
      SUMMARY+=("- pre-commit \`${repo#https://github.com/}\`: \`${rev}\` → \`${latest}\`")
      if [[ "${apply}" == "true" ]]; then
        # Rewrite the rev on the line right after this repo: line only.
        awk -v r="${repo}" -v old="${rev}" -v new="${latest}" '
          index($0, "repo: " r) { inrepo = 1 }
          inrepo && $1 == "rev:" && $2 == old { sub(old, new); inrepo = 0 }
          { print }' "${file}" > "${file}.tmp" && mv "${file}.tmp" "${file}"
      fi
    else
      echo "hooks: ${repo##*/} ${rev} is current"
    fi
    repo=""
  done <<< "${content}"
}

check_runner() {
  local have latest
  if command -v packer >/dev/null 2>&1; then
    have=$(packer version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)
    latest=$(latest_packer || true)
    if [[ -n "${have}" && -n "${latest}" ]] && version_lt "${have}" "${latest}"; then
      echo "runner: packer ${have} → ${latest}"
      RUNNER_SUMMARY+=("- packer: ${have} → ${latest}")
    else
      echo "runner: packer ${have:-?} (latest ${latest:-?})"
    fi
  fi
  if command -v govc >/dev/null 2>&1; then
    have=$(govc version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)
    latest=$(bare "$(latest_release vmware/govmomi || true)")
    if [[ -n "${have}" && -n "${latest}" ]] && version_lt "${have}" "${latest}"; then
      echo "runner: govc ${have} → ${latest}"
      RUNNER_SUMMARY+=("- govc: ${have} → ${latest}")
    else
      echo "runner: govc ${have:-?} (latest ${latest:-?})"
    fi
  fi
}

write_outputs() {
  local drift=false runner_drift=false
  [[ ${#SUMMARY[@]} -gt 0 ]] && drift=true
  [[ ${#RUNNER_SUMMARY[@]} -gt 0 ]] && runner_drift=true
  [[ -n "${GITHUB_OUTPUT:-}" ]] || return 0
  {
    echo "drift=${drift}"
    echo "runner_drift=${runner_drift}"
    echo "summary<<__SUMMARY__"
    [[ ${#SUMMARY[@]} -gt 0 ]] && printf '%s\n' "${SUMMARY[@]}"
    echo "__SUMMARY__"
    echo "runner_summary<<__SUMMARY__"
    [[ ${#RUNNER_SUMMARY[@]} -gt 0 ]] && printf '%s\n' "${RUNNER_SUMMARY[@]}"
    echo "__SUMMARY__"
  } >> "${GITHUB_OUTPUT}"
}

main() {
  local apply=false
  case "${1:-}" in
    --apply) apply=true ;;
    "") ;;
    *) echo "usage: $0 [--apply]" >&2; exit 2 ;;
  esac
  check_plugin "${apply}"
  check_hooks "${apply}"
  check_runner
  write_outputs
}

# Run only when executed; when sourced (by the tests), just define functions.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
