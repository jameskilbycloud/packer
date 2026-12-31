#!/usr/bin/env bash
# =============================================================================
# packer-build-retry.sh
# Run `packer build`, retrying once on a failure that looks transient.
#
# Retry policy: a failure is retried only when the last 200 lines of the
# Packer log match a transient pattern (vCenter API blips, ISO datastore
# hiccups, DRS migrations, network resets) or an SSH / IP timeout (the 26.04
# subiquity network-observer loop is probabilistic, so a fresh attempt often
# succeeds). Anything else (provisioner exit non-zero, validation error,
# missing variable) exits at once so real bugs aren't hidden behind repeated
# builds.
#
# Log scoping: Packer opens PACKER_LOG_PATH with O_TRUNC on every invocation,
# so at the end of an attempt the file holds only that attempt's output and
# `tail -n 200` already scopes the match to it. (An earlier byte-diff approach
# silently broke retries when consecutive attempts produced logs of the same
# size.) The last 200 lines, not the whole log, so a benign transient that
# recovered 20 minutes earlier (apt retries, a DNS blip) doesn't trigger one.
#
# -on-error=abort leaves the failed VM running for the screenshot step in the
# workflow (with -on-error=cleanup Packer destroys it about two seconds before
# any later step can reach it). Between attempts that VM is destroyed here,
# via destroy-build-vms.sh, so the retry doesn't collide on vm_name. After the
# FINAL attempt it is left for the workflow's screenshot and "Destroy orphaned
# VM" steps. -force lets a retry overwrite any leftover artefacts.
#
# Required env:
#   PACKER_ONLY      — value for -only (e.g. "ubuntu-2404.*")
#   NAME_PATTERN     — the build's VM-name glob, for the pre-retry cleanup
#   PACKER_LOG_PATH  — Packer log file (PACKER_LOG=1 must also be set)
#   GOVC_* (URL, USERNAME, PASSWORD, DATACENTER) — for the pre-retry cleanup
# Optional env:
#   PARALLEL_BUILDS  — value for -parallel-builds (default 1)
#   MAX_ATTEMPTS     — default 2
#   VAR_FILE         — default runner.pkrvars.hcl
#   RETRY_BACKOFF_SECONDS — base backoff; attempt N sleeps N× this (default 60)
#   PACKER_DIR       — template directory (default ".")
#
# Sourcing this file (instead of running it) defines classify_failure only,
# so the tests can exercise the retry decision without running Packer.
# =============================================================================

TRANSIENT_PATTERN='connection refused|i/o timeout|tls handshake|no route to host|temporary failure|service unavailable|context deadline exceeded|cannot connect|dial tcp|server closed|unexpected EOF|connection reset'
TIMEOUT_PATTERN='Timeout waiting for SSH|Timeout waiting for IP'

# classify_failure <log> → prints "timeout", "transient" or "fatal".
# grep reads from a process substitution, not a pipe: with pipefail,
# `tail | grep -q` can fail when grep exits on the first match and tail takes
# SIGPIPE, which would skip a retry (shellcheck SC2337).
classify_failure() {
  local log="$1"
  if grep -qE "${TIMEOUT_PATTERN}" < <(tail -n 200 "${log}" 2>/dev/null); then
    echo timeout
  elif grep -qiE "${TRANSIENT_PATTERN}" < <(tail -n 200 "${log}" 2>/dev/null); then
    echo transient
  else
    echo fatal
  fi
}

main() {
  set -uo pipefail   # no -e: packer's exit status is handled explicitly

  : "${PACKER_ONLY:?Set PACKER_ONLY}"
  : "${NAME_PATTERN:?Set NAME_PATTERN}"
  : "${PACKER_LOG_PATH:?Set PACKER_LOG_PATH}"
  PARALLEL_BUILDS="${PARALLEL_BUILDS:-1}"
  MAX_ATTEMPTS="${MAX_ATTEMPTS:-2}"
  VAR_FILE="${VAR_FILE:-runner.pkrvars.hcl}"
  RETRY_BACKOFF_SECONDS="${RETRY_BACKOFF_SECONDS:-60}"
  PACKER_DIR="${PACKER_DIR:-.}"
  local attempt rc kind backoff
  SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

  attempt=1
  while [[ ${attempt} -le ${MAX_ATTEMPTS} ]]; do
    echo ""
    echo "═══════════════════════════════════════════════════════════════"
    echo "  Build attempt ${attempt}/${MAX_ATTEMPTS}"
    echo "═══════════════════════════════════════════════════════════════"

    packer build \
      -var-file="${VAR_FILE}" \
      -only="${PACKER_ONLY}" \
      -parallel-builds="${PARALLEL_BUILDS}" \
      -on-error=abort \
      -timestamp-ui \
      -force \
      "${PACKER_DIR}"
    rc=$?

    if [[ ${rc} -eq 0 ]]; then
      [[ ${attempt} -gt 1 ]] && echo "==> Build succeeded on retry (attempt ${attempt})"
      exit 0
    fi

    if [[ ${attempt} -ge ${MAX_ATTEMPTS} ]]; then
      echo "==> Build failed after ${MAX_ATTEMPTS} attempts (final exit code: ${rc})"
      exit "${rc}"
    fi

    kind=$(classify_failure "${PACKER_LOG_PATH}")
    if [[ "${kind}" == "fatal" ]]; then
      echo "==> Failure does not match transient patterns in the last 200 lines of this attempt; not retrying."
      echo "==> Likely cause: validation error, provisioner script failure,"
      echo "    or vSphere config issue. Investigate the log above."
      exit "${rc}"
    fi

    backoff=$((RETRY_BACKOFF_SECONDS * attempt))
    echo "==> Failure looks transient (${kind}, matched in the last 200 lines of this attempt). Retrying in ${backoff}s..."
    LOG_PREFIX="    Pre-retry cleanup: " bash "${SCRIPT_DIR}/destroy-build-vms.sh" || true
    sleep "${backoff}"
    attempt=$((attempt + 1))
  done
}

# Run only when executed; when sourced (by the tests), just define functions.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
