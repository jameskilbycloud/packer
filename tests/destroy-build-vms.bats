#!/usr/bin/env bats
load test_helper

@test "destroys only the VM vCenter reports as a non-template" {
  vm ubuntu-2404-server-20261227 true
  vm ubuntu-2404-server-20261220 true
  vm ubuntu-2404-server-20261231 false
  vm ubuntu-2404-server-20261201-quarantined-r7 true packer/quarantine
  NAME_PATTERN='ubuntu-2404-server-*' run bash "${SCRIPTS}/destroy-build-vms.sh"
  [ "$status" -eq 0 ]
  [ "$(vms)" = "$(printf '%s\n' ubuntu-2404-server-20261201-quarantined-r7 ubuntu-2404-server-20261220 ubuntu-2404-server-20261227)" ]
  [[ "$output" == *"Destroyed 1 build VM(s)."* ]]
}

@test "keeps a VM whose template state can't be read" {
  vm ubuntu-2404-server-20261231 error
  NAME_PATTERN='ubuntu-2404-server-*' run bash "${SCRIPTS}/destroy-build-vms.sh"
  [ "$status" -eq 0 ]
  [ "$(vms)" = ubuntu-2404-server-20261231 ]
  [[ "$output" == *"config.template=unknown"* ]]
  ! called vm.destroy
}

@test "a combined glob leaves sibling templates alone" {
  vm ubuntu-2404-server-20261231 true
  vm ubuntu-2404-desktop-20261231 false
  vm ubuntu-2404-xubuntu-20261231 true
  vm ubuntu-2204-server-20261231 false
  NAME_PATTERN='ubuntu-2404-*' run bash "${SCRIPTS}/destroy-build-vms.sh"
  [ "$status" -eq 0 ]
  [ "$(vms)" = "$(printf '%s\n' ubuntu-2204-server-20261231 ubuntu-2404-server-20261231 ubuntu-2404-xubuntu-20261231)" ]
}

@test "no matches is not an error" {
  NAME_PATTERN='ubuntu-2404-server-*' run bash "${SCRIPTS}/destroy-build-vms.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"nothing to clean up"* ]]
}

@test "a failed destroy is reported but does not stop the loop" {
  vm ubuntu-2404-server-20261231 false
  FAKE_FAIL=vm.destroy NAME_PATTERN='ubuntu-2404-server-*' run bash "${SCRIPTS}/destroy-build-vms.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"destroy failed"* ]]
}
