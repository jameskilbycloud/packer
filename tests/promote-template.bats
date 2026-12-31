#!/usr/bin/env bats
load test_helper

promote() {
  TEMPLATE_PATTERN='candidate-ubuntu-2404-server-*' RUN_NUMBER=42 run bash "${SCRIPTS}/promote-template.sh"
}

@test "the candidate takes its real name" {
  vm candidate-ubuntu-2404-server-20261231 true
  vm ubuntu-2404-server-20261227 true
  promote
  [ "$status" -eq 0 ]
  [ "$(vms)" = "$(printf '%s\n' ubuntu-2404-server-20261227 ubuntu-2404-server-20261231)" ]
}

@test "a same-day template is replaced only by the tested candidate" {
  vm ubuntu-2404-server-20261231 true
  vm candidate-ubuntu-2404-server-20261231 true
  promote
  [ "$status" -eq 0 ]
  [ "$(vms)" = ubuntu-2404-server-20261231 ]
  called "object.rename /DC/vm/packer/ubuntu-2404-server-20261231 ubuntu-2404-server-20261231-replaced-r42"
  called "vm.destroy /DC/vm/packer/ubuntu-2404-server-20261231-replaced-r42"
}

@test "a failed rename restores the same-day template" {
  vm ubuntu-2404-server-20261231 true
  vm candidate-ubuntu-2404-server-20261231 true
  # Fail the SECOND object.rename (the candidate's) only.
  mkdir -p "${BATS_TEST_TMPDIR}/bin2"
  cat > "${BATS_TEST_TMPDIR}/bin2/govc" <<'SH'
#!/usr/bin/env bash
if [[ "$1" == object.rename && "$2" == */candidate-* ]]; then exit 1; fi
exec "${REAL_GOVC}" "$@"
SH
  chmod +x "${BATS_TEST_TMPDIR}/bin2/govc"
  REAL_GOVC="${BATS_TEST_DIRNAME}/bin/govc" PATH="${BATS_TEST_TMPDIR}/bin2:${PATH}" promote
  [ "$status" -eq 1 ]
  [ "$(vms)" = "$(printf '%s\n' candidate-ubuntu-2404-server-20261231 ubuntu-2404-server-20261231)" ]
  ! called vm.destroy
}

@test "refuses to replace a same-name VM that is not a template" {
  vm ubuntu-2404-server-20261231 false
  vm candidate-ubuntu-2404-server-20261231 true
  promote
  [ "$status" -eq 1 ]
  ! called object.rename
}

@test "a candidate still being built (not a template) is not promoted" {
  vm candidate-ubuntu-2404-server-20261231 false
  promote
  [ "$status" -eq 1 ]
  [[ "$output" == *"No candidate template"* ]]
}

@test "the newest candidate wins" {
  vm candidate-ubuntu-2404-server-20261230 true
  vm candidate-ubuntu-2404-server-20261231 true
  promote
  [ "$status" -eq 0 ]
  [ "$(vms)" = "$(printf '%s\n' candidate-ubuntu-2404-server-20261230 ubuntu-2404-server-20261231)" ]
}
