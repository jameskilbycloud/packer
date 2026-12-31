#!/usr/bin/env bats
load test_helper

promote() { LIBRARY=Packer-ISOs ITEM=ubuntu-2404-server run bash "${SCRIPTS}/promote-library-item.sh"; }

@test "candidate becomes live, live becomes previous" {
  item ubuntu-2404-server
  item ubuntu-2404-server-previous
  item ubuntu-2404-server-candidate
  promote
  [ "$status" -eq 0 ]
  [ "$(items)" = "$(printf '%s\n' ubuntu-2404-server ubuntu-2404-server-previous)" ]
  called "library.rm /Packer-ISOs/ubuntu-2404-server-previous"
}

@test "first promotion with no live item" {
  item ubuntu-2404-server-candidate
  promote
  [ "$status" -eq 0 ]
  [ "$(items)" = ubuntu-2404-server ]
}

@test "no candidate leaves the live item untouched" {
  item ubuntu-2404-server
  promote
  [ "$status" -eq 0 ]
  [ "$(items)" = ubuntu-2404-server ]
  ! called library.update
}
