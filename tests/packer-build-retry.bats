#!/usr/bin/env bats
load test_helper

retry() {
  PACKER_ONLY='ubuntu-2404.*' NAME_PATTERN='ubuntu-2404-server-*' \
    PACKER_LOG_PATH="${BATS_TEST_TMPDIR}/packer.log" RETRY_BACKOFF_SECONDS=0 \
    run bash "${SCRIPTS}/packer-build-retry.sh"
}
attempts() { wc -l < "${FAKE_STATE}/packer-calls" | tr -d ' '; }

@test "classify_failure: SSH and IP timeouts" {
  source "${SCRIPTS}/packer-build-retry.sh"
  printf 'x\nTimeout waiting for IP.\n' > "${BATS_TEST_TMPDIR}/log"
  [ "$(classify_failure "${BATS_TEST_TMPDIR}/log")" = timeout ]
}

@test "classify_failure: transient patterns are case-insensitive" {
  source "${SCRIPTS}/packer-build-retry.sh"
  echo "TLS Handshake timeout" > "${BATS_TEST_TMPDIR}/log"
  [ "$(classify_failure "${BATS_TEST_TMPDIR}/log")" = transient ]
}

@test "classify_failure: only the last 200 lines count" {
  source "${SCRIPTS}/packer-build-retry.sh"
  { echo "dial tcp: connection refused"; for _ in $(seq 1 200); do echo ok; done
    echo "Script exited with non-zero exit status: 1"; } > "${BATS_TEST_TMPDIR}/log"
  [ "$(classify_failure "${BATS_TEST_TMPDIR}/log")" = fatal ]
}

@test "classify_failure: a missing log is fatal" {
  source "${SCRIPTS}/packer-build-retry.sh"
  [ "$(classify_failure "${BATS_TEST_TMPDIR}/nope")" = fatal ]
}

@test "success on the first attempt" {
  FAKE_PACKER_OUTCOMES="ok" retry
  [ "$status" -eq 0 ]
  [ "$(attempts)" -eq 1 ]
}

@test "a fatal failure is not retried" {
  FAKE_PACKER_OUTCOMES="fatal ok" retry
  [ "$status" -eq 1 ]
  [ "$(attempts)" -eq 1 ]
  [[ "$output" == *"not retrying"* ]]
}

@test "an SSH timeout is retried, and the cleanup keeps templates" {
  vm ubuntu-2404-server-20261227 true
  vm ubuntu-2404-server-20261231 false
  FAKE_PACKER_OUTCOMES="timeout ok" retry
  [ "$status" -eq 0 ]
  [ "$(attempts)" -eq 2 ]
  [[ "$output" == *"Build succeeded on retry (attempt 2)"* ]]
  [ "$(vms)" = ubuntu-2404-server-20261227 ]
}

@test "a transient failure is retried at most MAX_ATTEMPTS times" {
  FAKE_PACKER_OUTCOMES="transient transient transient" retry
  [ "$status" -eq 1 ]
  [ "$(attempts)" -eq 2 ]
  [[ "$output" == *"failed after 2 attempts"* ]]
}

@test "the final failed attempt's VM is left for the screenshot step" {
  vm ubuntu-2404-server-20261231 false
  FAKE_PACKER_OUTCOMES="timeout timeout" retry
  [ "$status" -eq 1 ]
  # One pre-retry cleanup (one `govc find`) before attempt 2, none after the
  # last attempt: that VM belongs to the workflow's screenshot step.
  [ "$(grep -c '^find' "${FAKE_STATE}/calls")" -eq 1 ]
}

@test "packer gets the leg's -only and -parallel-builds" {
  FAKE_PACKER_OUTCOMES="ok" PARALLEL_BUILDS=3 retry
  grep -q -- '-only=ubuntu-2404.\* -parallel-builds=3 -on-error=abort' "${FAKE_STATE}/packer-calls"
}
