#!/usr/bin/env bats
load test_helper

quarantine() {
  VSPHERE_FOLDER=packer TEMPLATE_PATTERN='ubuntu-2404-server-*' RUN_NUMBER=42 \
    run bash "${SCRIPTS}/quarantine-template.sh"
}

@test "renames and moves the newest live template" {
  vm ubuntu-2404-server-20261227 true
  vm ubuntu-2404-server-20261231 true
  quarantine
  [ "$status" -eq 0 ]
  grep -q '^/DC/vm/packer/quarantine/ubuntu-2404-server-20261231-quarantined-r42 true$' "${FAKE_STATE}/vms"
  grep -q '^/DC/vm/packer/ubuntu-2404-server-20261227 true$' "${FAKE_STATE}/vms"
}

@test "ignores non-templates and already-quarantined templates" {
  vm ubuntu-2404-server-20261231 false
  vm ubuntu-2404-server-20261230-quarantined-r41 true packer/quarantine
  quarantine
  [ "$status" -eq 0 ]
  [[ "$output" == *"nothing to do"* ]]
  ! called object.rename
}

@test "a failed rename stops before the move" {
  vm ubuntu-2404-server-20261231 true
  FAKE_FAIL=object.rename quarantine
  [ "$status" -eq 1 ]
  ! called object.mv
}

@test "a candidate is quarantined without its prefix" {
  vm candidate-ubuntu-2404-server-20261231 true
  vm ubuntu-2404-server-20261227 true
  VSPHERE_FOLDER=packer TEMPLATE_PATTERN='candidate-ubuntu-2404-server-*' CANDIDATE_PREFIX=candidate- RUN_NUMBER=42 \
    run bash "${SCRIPTS}/quarantine-template.sh"
  [ "$status" -eq 0 ]
  grep -q '^/DC/vm/packer/quarantine/ubuntu-2404-server-20261231-quarantined-r42 true$' "${FAKE_STATE}/vms"
  grep -q '^/DC/vm/packer/ubuntu-2404-server-20261227 true$' "${FAKE_STATE}/vms"
}
