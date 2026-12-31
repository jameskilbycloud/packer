#!/usr/bin/env bats
load test_helper

@test "keeps the newest RETAIN templates per group" {
  vm ubuntu-2404-server-20261213 true
  vm ubuntu-2404-server-20261220 true
  vm ubuntu-2404-server-20261227 true
  vm ubuntu-2404-desktop-20261220 true
  vm ubuntu-2404-desktop-20261227 true
  NAME_PATTERN='ubuntu-2404-*' RETAIN=2 QUARANTINE_RETAIN_DAYS=0 run bash "${SCRIPTS}/prune-templates.sh"
  [ "$status" -eq 0 ]
  [ "$(vms)" = "$(printf '%s\n' ubuntu-2404-desktop-20261220 ubuntu-2404-desktop-20261227 ubuntu-2404-server-20261220 ubuntu-2404-server-20261227)" ]
}

@test "never prunes non-templates or quarantined templates" {
  vm ubuntu-2404-server-20261201 false
  vm ubuntu-2404-server-20261202 true
  vm ubuntu-2404-server-20261203 true
  vm ubuntu-2404-server-20261101-quarantined-r1 true packer/quarantine
  NAME_PATTERN='ubuntu-2404-server-*' RETAIN=1 QUARANTINE_RETAIN_DAYS=0 run bash "${SCRIPTS}/prune-templates.sh"
  [ "$status" -eq 0 ]
  [ "$(vms)" = "$(printf '%s\n' ubuntu-2404-server-20261101-quarantined-r1 ubuntu-2404-server-20261201 ubuntu-2404-server-20261203)" ]
}

@test "DRY_RUN destroys nothing" {
  vm ubuntu-2404-server-20261213 true
  vm ubuntu-2404-server-20261220 true
  vm ubuntu-2404-server-20261227 true
  NAME_PATTERN='ubuntu-2404-server-*' RETAIN=1 DRY_RUN=true QUARANTINE_RETAIN_DAYS=0 run bash "${SCRIPTS}/prune-templates.sh"
  [ "$status" -eq 0 ]
  [ "$(vms | wc -l | tr -d ' ')" -eq 3 ]
  ! called vm.destroy
}

@test "quarantine retention drops only old quarantined templates" {
  vm ubuntu-2404-server-20000101-quarantined-r1 true packer/quarantine
  vm "ubuntu-2404-server-$(date -u +%Y%m%d)-quarantined-r2" true packer/quarantine
  NAME_PATTERN='ubuntu-2404-server-*' QUARANTINE_RETAIN_DAYS=30 run bash "${SCRIPTS}/prune-templates.sh"
  [ "$status" -eq 0 ]
  [ "$(vms)" = "ubuntu-2404-server-$(date -u +%Y%m%d)-quarantined-r2" ]
}
