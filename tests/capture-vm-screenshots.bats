#!/usr/bin/env bats
load test_helper

@test "screenshots only non-template VMs" {
  vm ubuntu-2404-server-20261227 true
  vm ubuntu-2404-server-20261231 false
  NAME_PATTERN='ubuntu-2404-server-*' SHOT_DIR="${BATS_TEST_TMPDIR}/shots" \
    run bash "${SCRIPTS}/capture-vm-screenshots.sh"
  [ "$status" -eq 0 ]
  [ "$(find "${BATS_TEST_TMPDIR}/shots" -name '*.png' | wc -l | tr -d ' ')" -eq 1 ]
  ls "${BATS_TEST_TMPDIR}/shots" | grep -q 'ubuntu-2404-server-20261231.png'
  [[ "$output" == *"Skipping (config.template=true)"* ]]
}

@test "a failed capture is logged, not fatal" {
  vm ubuntu-2404-server-20261231 false
  FAKE_FAIL=vm.console NAME_PATTERN='ubuntu-2404-server-*' SHOT_DIR="${BATS_TEST_TMPDIR}/shots" \
    run bash "${SCRIPTS}/capture-vm-screenshots.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"screenshot failed"* ]]
}
