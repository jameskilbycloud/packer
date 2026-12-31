# shellcheck shell=bash disable=SC2034  # REPO_ROOT / SCRIPTS are used by the .bats files
# Shared setup for the bats tests: puts the fake govc and packer first on
# PATH and gives each test an empty inventory.
REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
SCRIPTS="${REPO_ROOT}/scripts"

setup() {
  export FAKE_STATE="${BATS_TEST_TMPDIR}/state"
  mkdir -p "${FAKE_STATE}"
  : > "${FAKE_STATE}/vms"; : > "${FAKE_STATE}/library"; : > "${FAKE_STATE}/calls"
  export PATH="${BATS_TEST_DIRNAME}/bin:${PATH}"
  export GOVC_URL=https://vc.example GOVC_USERNAME=u GOVC_PASSWORD=p GOVC_DATACENTER=DC
  unset FAKE_FAIL
}

# vm <name> <config.template> [folder] — add a VM to the fake inventory.
vm() { echo "/DC/vm/${3:-packer}/$1 $2" >> "${FAKE_STATE}/vms"; }
# item <name> [library] — add a Content Library item.
item() { echo "/${2:-Packer-ISOs}/$1" >> "${FAKE_STATE}/library"; }

vms()     { awk '{ print $1 }' "${FAKE_STATE}/vms" | sed 's|.*/||' | sort; }
items()   { sed 's|.*/||' "${FAKE_STATE}/library" | sort; }
called()  { grep -q -- "$1" "${FAKE_STATE}/calls"; }
