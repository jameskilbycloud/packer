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
  [[ "$output" == *"No stale library candidates"* ]]
}

@test "destroys this leg's leftover candidate templates and VMs, nothing else" {
  vm candidate-ubuntu-2404-server-20261230 true
  vm candidate-ubuntu-2404-desktop-20261230 false
  vm candidate-ubuntu-2204-server-20261230 true
  vm ubuntu-2404-server-20261227 true
  vm ubuntu-2404-server-20261220-quarantined-r9 true packer/quarantine
  LIBRARY=Packer-ISOs VM_GLOB='ubuntu-2404-*' run bash "${SCRIPTS}/clear-stale-candidates.sh"
  [ "$status" -eq 0 ]
  [ "$(vms)" = "$(printf '%s\n' candidate-ubuntu-2204-server-20261230 ubuntu-2404-server-20261220-quarantined-r9 ubuntu-2404-server-20261227)" ]
}

@test "CANDIDATE_PREFIX='' skips the inventory pass" {
  vm candidate-ubuntu-2404-server-20261230 true
  CANDIDATE_PREFIX='' LIBRARY=Packer-ISOs VM_GLOB='ubuntu-2404-*' run bash "${SCRIPTS}/clear-stale-candidates.sh"
  [ "$status" -eq 0 ]
  [ "$(vms)" = candidate-ubuntu-2404-server-20261230 ]
}
