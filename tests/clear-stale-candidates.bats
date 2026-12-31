#!/usr/bin/env bats
load test_helper

@test "removes only this leg's candidates" {
  item ubuntu-2404-server
  item ubuntu-2404-server-candidate
  item ubuntu-2404-desktop-candidate
  item ubuntu-2204-server-candidate
  LIBRARY=Packer-ISOs VM_GLOB='ubuntu-2404-*' run bash "${SCRIPTS}/clear-stale-candidates.sh"
  [ "$status" -eq 0 ]
  [ "$(items)" = "$(printf '%s\n' ubuntu-2204-server-candidate ubuntu-2404-server)" ]
}

@test "a single-target leg leaves its siblings' candidates" {
  item ubuntu-2404-server-candidate
  item ubuntu-2404-desktop-candidate
  LIBRARY=Packer-ISOs VM_GLOB='ubuntu-2404-server-*' run bash "${SCRIPTS}/clear-stale-candidates.sh"
  [ "$status" -eq 0 ]
  [ "$(items)" = ubuntu-2404-desktop-candidate ]
}

@test "nothing to clear" {
  item ubuntu-2404-server
  LIBRARY=Packer-ISOs VM_GLOB='ubuntu-2404-server-*' run bash "${SCRIPTS}/clear-stale-candidates.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"No stale candidates"* ]]
}
