#!/usr/bin/env bats
load test_helper

# Run against a copy of the two pinned files, with the network lookups
# replaced by fixed answers.
setup_fixture() {
  export REPO_ROOT="${BATS_TEST_TMPDIR}/repo"
  mkdir -p "${REPO_ROOT}"
  cat > "${REPO_ROOT}/packer.pkr.hcl" <<'HCL'
packer {
  required_version = ">= 1.14.0"
  required_plugins {
    vsphere = {
      version = "~> 2.3.0"
      source  = "github.com/vmware/vsphere"
    }
  }
}
HCL
  cat > "${REPO_ROOT}/.pre-commit-config.yaml" <<'YAML'
repos:
  - repo: https://github.com/pre-commit/pre-commit-hooks
    rev: v5.0.0
    hooks:
      - id: trailing-whitespace
  - repo: local
    hooks:
      - id: packer-fmt
  - repo: https://github.com/adrienverge/yamllint
    rev: v1.38.0
    hooks:
      - id: yamllint
YAML
  source "${SCRIPTS}/check-tool-updates.sh"
  latest_release() { echo "v${PLUGIN_LATEST:-2.5.1}"; }
  latest_tag() {
    case "$1" in
      *pre-commit-hooks) echo v6.0.0 ;;
      *yamllint)         echo v1.38.0 ;;
    esac
  }
}

@test "version_lt compares numerically, ignoring a leading v" {
  source "${SCRIPTS}/check-tool-updates.sh"
  version_lt 2.3 2.5
  version_lt v1.9.0 v1.10.0
  ! version_lt 2.5 2.5
  ! version_lt v2.5.1 2.5.0
}

@test "a newer plugin minor is drift; --apply moves the pin to ~> X.Y.0" {
  setup_fixture
  check_plugin true
  [ "${#SUMMARY[@]}" -eq 1 ]
  grep -q 'version = "~> 2.5.0"' "${REPO_ROOT}/packer.pkr.hcl"
  grep -q 'required_version = ">= 1.14.0"' "${REPO_ROOT}/packer.pkr.hcl"
}

@test "a newer plugin patch is not drift (~> already adopts it)" {
  setup_fixture
  PLUGIN_LATEST=2.3.4 check_plugin true
  [ "${#SUMMARY[@]}" -eq 0 ]
  grep -q 'version = "~> 2.3.0"' "${REPO_ROOT}/packer.pkr.hcl"
}

@test "hooks: only the outdated rev is rewritten; local repos are ignored" {
  setup_fixture
  check_hooks true
  [ "${#SUMMARY[@]}" -eq 1 ]
  [[ "${SUMMARY[0]}" == *"pre-commit/pre-commit-hooks"*"v6.0.0"* ]]
  grep -q 'rev: v6.0.0' "${REPO_ROOT}/.pre-commit-config.yaml"
  grep -q 'rev: v1.38.0' "${REPO_ROOT}/.pre-commit-config.yaml"
  [ "$(grep -c 'rev:' "${REPO_ROOT}/.pre-commit-config.yaml")" -eq 2 ]
}

@test "without --apply nothing is rewritten" {
  setup_fixture
  check_plugin false
  check_hooks false
  [ "${#SUMMARY[@]}" -eq 2 ]
  grep -q 'version = "~> 2.3.0"' "${REPO_ROOT}/packer.pkr.hcl"
  grep -q 'rev: v5.0.0' "${REPO_ROOT}/.pre-commit-config.yaml"
}

@test "outputs carry drift flags and the summary" {
  setup_fixture
  export GITHUB_OUTPUT="${BATS_TEST_TMPDIR}/out"
  check_plugin false
  write_outputs
  grep -q '^drift=true$' "${GITHUB_OUTPUT}"
  grep -q '^runner_drift=false$' "${GITHUB_OUTPUT}"
  grep -q 'vsphere plugin' "${GITHUB_OUTPUT}"
}
