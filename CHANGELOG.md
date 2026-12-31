# Changelog

All notable changes to this project are documented here. The format is based
on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and this project
adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- **`check-tool-updates` workflow** (Mondays 06:30 UTC) for the versions
  Dependabot can't track. `scripts/check-tool-updates.sh` compares the
  vsphere plugin pin (a newer minor than `~>` allows) and the pre-commit
  hook revs against their latest releases and opens one bump PR, and
  compares the runner's `packer` and `govc` against theirs and keeps a
  "Runner tools out of date" issue current. Its first run will propose
  vsphere `~> 2.3.0` → `~> 2.5.0` and newer pre-commit-hooks, shellcheck,
  yamllint and gitleaks, and report packer 1.15.4 → 1.16.3 on the runner.

- **Xubuntu 24.04 desktop template (`ubuntu-2404-xubuntu`).** Xfce on
  LightDM, X11 only, for tools that capture the screen or send input through
  X11 and don't support Wayland (for example NVIDIA NOCA's computer-use
  controllers, which need an X11 session on Ubuntu 24.04). It is a third
  source in the `ubuntu-2404` build with the same hardware and install as
  the GNOME desktop; `desktop.sh` installs `xubuntu-desktop-minimal`,
  `lightdm` and `network-manager` when `DESKTOP_FLAVOUR=xubuntu`. New goss
  specs `goss/xubuntu.yaml` and `goss/xubuntu-clone.yaml` (checked by
  `check-goss-drift.sh`). New `2404-xubuntu` build target; `all`,
  `all-linux` and `all-desktops` include it, and the combined 24.04 leg now
  runs `-parallel-builds=3`. `vmtools.sh` also treats LightDM as a desktop.

- **`windows_versions` input on `upload-isos.yml`** (`WINDOWS_VERSIONS` in
  `scripts/upload-isos.sh`). Choose Windows evaluation ISOs by version, the
  same way as `ubuntu_versions`: any of `2025 2022 2019 11`, or `all`. Each
  maps to its `windows-*-eval` extras slug. It's blank by default, so the
  automatic `check-iso-updates` dispatch still uploads Ubuntu only. An
  unknown version fails before any vSphere call.

- **`scripts/download.sh` and `scripts/download.ps1`** download a guest OS
  ISO to the local machine and verify its checksum, from a menu or from
  flags (`--auto-continue` for scripts). Adapted from `download.sh` in
  vmware/packer-examples-for-vsphere (BSD-2-Clause), reading a new
  `scripts/iso-catalog.json` (Ubuntu Server 22.04 / 24.04 / 26.04, and the
  Windows Server 2025 / 2022 / 2019 and Windows 11 Enterprise evaluations).
  Windows support: the bash script runs under Git Bash, MSYS2, Cygwin and
  WSL (it strips CRLFs from native `jq.exe`, accepts `C:\` paths, and
  falls back to PowerShell `Get-FileHash` or `certutil` for checksums).
  The PowerShell twin needs neither bash nor jq. ISOs land in the
  gitignored `iso/`.

### Changed

- **CI builds candidate templates, and they get their real name only
  after smoke passes.** Builds now produce
  `candidate-ubuntu-<ver>-<role>-<date>` (new Packer variable
  `vm_name_prefix`, empty for local builds). After smoke passes, the new
  `scripts/promote-template.sh` renames it to `ubuntu-<ver>-<role>-<date>`;
  if it fails smoke it is quarantined without the prefix. Two problems go
  away:
  - An untested template no longer sits in the inventory under a name
    anything cloning "the newest `ubuntu-2404-server-*`" would pick (run
    52880696940 left one there for nine hours after its smoke was
    cancelled).
  - A same-day rebuild no longer destroys that day's tested template
    before the new build has succeeded. `-force` now only overwrites an
    earlier candidate, and promotion swaps the old same-day template out
    only once the new one has passed.
  - Prune moved from the build job to the smoke job, after promotion, so
    only tested templates count towards `TEMPLATE_RETENTION_COUNT` and a
    failed smoke no longer costs a rollback template.
  - "Clear stale candidates" also removes leftover `candidate-*` templates
    and VMs, and the failure cleanup and screenshots only look at
    `candidate-*` names. The smoke leg of a failed build now fails at once
    instead of passing against an older template.

- **The build workflow's inline bash now lives in scripts, with tests.**
  The retry loop (`packer-build-retry.sh`), the failed-VM cleanup
  (`destroy-build-vms.sh`, also used before a retry), the failure
  screenshots (`capture-vm-screenshots.sh`) and the stale-candidate
  clearing (`clear-stale-candidates.sh`) moved out of
  `build-templates.yml` unchanged in behaviour. New bats tests in `tests/`
  run them, plus `prune-templates.sh`, `quarantine-template.sh` and
  `promote-library-item.sh`, against a fake `govc` and `packer`; the new
  `Tests` workflow runs them on every PR on a GitHub-hosted runner.

- **`VSPHERE_INSECURE` is now a repository variable, not a secret.** A
  secret holding `true` made GitHub mask every `true` in the logs, so the
  cleanup steps printed `config.template=***` and `-force=***`. The
  workflows read `vars.VSPHERE_INSECURE` first and still fall back to the
  secret, so nothing breaks before you move it: set the variable, then
  delete the secret. Both seeders now set it as a variable.

- **Windows ISOs in the upload extras catalogue now track the latest
  Evaluation Center release.** `upload-isos.sh` used direct links pinned to
  old builds (Windows 11 was 23H2). It now uses Microsoft's
  `go.microsoft.com/fwlink` links, the same ones `scripts/iso-catalog.json`
  uses, so Windows 11 resolves to the current release (25H2 at the time of
  writing). The download catalogue now uses the upload script's filenames
  (`windows-*-eval.iso`), so both name the same Content Library items. The
  `upload-isos.yml` download-dir hint said 2 GB per ISO; it now says Windows
  ISOs need up to ~9 GB.

- **Content Library items are only replaced after the smoke test passes.**
  Previously Packer overwrote the live library item (e.g.
  `ubuntu-2404-server`) during the build, before the clone smoke test ran,
  so a build that failed smoke was still served from the library;
  quarantine only moved the inventory template. CI now publishes to
  `<item>-candidate` (new variable `vsphere_template_library_item_suffix`,
  empty by default, so local builds are unchanged). A new smoke-job step,
  `scripts/promote-library-item.sh`, renames the live item to
  `<item>-previous` and the candidate to `<item>` only when smoke passes.
  The build job removes stale candidates before Packer runs. The build
  user now also needs **Delete library item** on the template library.

### Fixed

- **`prune-templates.sh` skipped quarantine retention when the live prune
  found nothing.** Two early `exit 0`s (no matches, or no templates among
  them) ended the script before the quarantine pass, so quarantined
  templates outlived `QUARANTINE_RETAIN_DAYS`. Found by the new tests.

- **A failed or retried build could destroy the retained templates.**
  Since the `govc find` paths were made absolute (#84), the cleanup steps
  in `build-templates.yml` really do destroy VMs, and two of them couldn't
  tell a template from a half-built VM. "Destroy orphaned VM" read
  `VirtualMachines` / `Template` from `govc vm.info -json`, but govc 0.37+
  writes lowerCamel JSON, so every template looked like a non-template. The
  pre-retry cleanup didn't check at all. Either one would destroy every VM
  matching the leg's glob (e.g. `ubuntu-2404-*`): rollback templates,
  quarantined templates and templates a sibling source had just finished.
  All three cleanup steps (screenshot, pre-retry, orphan destroy) now use
  `govc object.collect -s <vm> config.template`, like
  `prune-templates.sh`, and destroy a VM only when vCenter reports
  `config.template=false`.

- **A blank `ubuntu_versions` uploaded every Ubuntu ISO.** The
  `upload-isos.yml` form says "blank for none", but `upload-isos.sh` used
  `${UBUNTU_VERSIONS:-…}`, which treats blank like unset and fell back to all
  three. A blank value now means none; leaving it unset (local runs) still
  means all three.

- **Builds could fail on an apt lock race during provisioning.**
  `setup.sh`, `desktop.sh` and `vmtools.sh` checked once that the dpkg
  lock was free, but apt-daily / unattended-upgrades could take it between
  apt-get calls, so `apt-get upgrade` exited 100 with "Could not get lock
  /var/lib/dpkg/lock-frontend" (26.04 desktop, run 49489224210). Every
  apt-get now passes `-o DPkg::Lock::Timeout=600` and waits for the lock.
- **`upload-isos.sh` labelled 26.04 as "Plucky Puffin"** (that's 25.04).
  The log heading now says "Resolute Raccoon".

- **`download.sh --deps` skipped the checksum-tool check.** It called
  `list_checksum_algorithms`, which was never defined, so it printed
  "command not found" and reported success. The function now lists the
  algorithms in `iso-catalog.json`.

- **`vmtools.sh` never ran its desktop branch.** The Xubuntu change made
  it check `dpkg -l gdm3 lightdm | grep -q '^ii'`. `dpkg -l` exits 1 when
  either name is unknown, and under `pipefail` that made the check fail on
  both desktops. No template was affected, because `desktop.sh` already
  installs `open-vm-tools-desktop`. Packages are now checked one at a time
  with `dpkg-query`.

- **`upload-isos.yml` ignored the `CONTENT_LIBRARY` repo variable.** Its
  `content_library` input defaulted to `Packer-ISOs`, so with the variable
  set, builds read ISOs from one library while uploads (including the
  automatic one from `check-iso-updates`) went to another. A blank input
  now means the variable, then `Packer-ISOs`.

- **`grep -q` at the end of a pipe under `pipefail`** (shellcheck SC2337)
  in `vsphere-preflight.sh` and the retry classifier in
  `build-templates.yml`. If grep exits on its first match and the writer
  takes SIGPIPE, the pipeline fails, which could report a reachable
  cluster as missing or skip a retry. They now read from here-strings or
  process substitution.

- **goss `file.contains` is now `file.contents`** in `server.yaml` and
  `server-clone.yaml`, removing goss's deprecation warning on every run.
  Same semantics.

- **`check-goss-drift.sh` failed with a Python traceback when PyYAML was
  missing**; it now says what to install. PyYAML is listed in the runner
  and contributor setup docs.

- **Documentation caught up with the code.** README: project tree (adds
  `data.pkr.hcl`, `promote-library-item.sh`, `check-goss-drift.sh`, the
  seeders and the composite action; plugin pin is `~> 2.3.0`), optional
  secrets and repo variables, and a corrected static-IP example (one
  nested `network:` form for every release, `routes` instead of
  `gateway4`). `docs/operations.md`: seven builds, `-parallel-builds` 3 on
  24.04, ISO lookup via data sources, the candidate → promote flow, the
  SSH/IP-timeout retry, all repo variables, and `cloud-init` in the scoped
  sudoers example. CONTRIBUTING no longer refers to a Makefile or says
  shellcheck isn't enforced. Stale comments in the HCL and
  `build-templates.yml` and the workflow diagram now include Xubuntu.

### Removed

- **`windows-10-enterprise-eval`** extras slug. Windows 10 is past end of
  support and Microsoft has no always-latest link for its evaluation.

## [2.0.0] — 2026-12-04

Major version because of the two breaking changes below: ISOs must now live
in a Content Library, and the per-release HCL files are now one file. The
other changes add features or fix bugs without breaking anything. Built
templates are now published to a Content Library, extra ISOs can be
uploaded, GitHub secrets can be seeded from a local file, and the smoke
test works on VMC.

### Breaking

- **ISOs are resolved from a Content Library only; the plain-datastore ISO
  mode is gone.** The build now finds each Ubuntu ISO with the
  `vsphere-content-library-item` data source (`name` glob +
  `latest = true`), replacing ~100 lines of govc/python UUID resolution in
  `build-templates.yml` and its three-tier point-release fallback. A newly
  imported point release is used as soon as `upload-isos.yml` imports it,
  with no variable to bump. **Removed:** the `vsphere_iso_datastore` and
  `ubuntu_{2204,2404,2604}_iso_path` variables, and
  `VSPHERE_ISO_LIBRARY_DATASTORE` from the build workflow's secret check
  (`upload-isos.yml` still uses it). **Migration:** import your ISOs into a
  Content Library (`upload-isos.yml` does this) and drop the removed
  variables from any `*.pkrvars.hcl`. PR #69.
- **`ubuntu-2204.pkr.hcl` / `ubuntu-2404.pkr.hcl` / `ubuntu-2604.pkr.hcl`
  collapsed into one `ubuntu.pkr.hcl`.** Source and build names are
  unchanged, so `-only=ubuntu-2404.*` keeps working; anything that
  references the old file names (local scripts, forks) needs updating.
  The build graph is identical; the 26.04 desktop source now sets
  `ip_wait_timeout = "30m"` explicitly (the same as the plugin default).
  PR #59.

### Added

- **`packer-plugin-vsphere` pinned to `~> 2.3.0`** (was `>= 2.1.2`, which
  silently picked up every release because `packer init` runs fresh on each
  job). 2.3.0 is the floor because earlier versions could surface an RPC
  panic instead of the real error on a failed cleanup, which defeats the
  workflow's log-based failure classification. PR #69.
- **Bulk-seed GitHub secrets and variables from a local env file.**
  `.secrets.env.example` lists every secret and repo variable the workflows
  consume; `scripts/seed-github-secrets.sh` (and a PowerShell twin,
  `seed-github-secrets.ps1`) reads a gitignored `.secrets.env` and routes
  each key to `gh secret set` or `gh variable set` as appropriate.
  `--dry-run` previews. PRs #60, #61.
- **ssh-direct smoke-test mode.** vSphere guest-operations file transfer
  connects the runner straight to the ESXi host, which VMC workloads can't
  reach, so the post-publish smoke test timed out there. With
  `SMOKE_SSH_PRIVATE_KEY` / `SMOKE_SSH_PUBLIC_KEY` set, the public key is
  baked into every template's `authorized_keys` and the smoke test SSHes
  straight to the clone. Unset, the existing guest-ops path is unchanged.
  PRs #66, #67.
- **Quarantine retention.** `prune-templates.sh` gains
  `QUARANTINE_RETAIN_DAYS` (default 30, `0` disables): quarantined
  templates older than the window are destroyed by the monthly
  `rotate-templates.yml` run. Honours `DRY_RUN`. PR #54.
- **Variable validation** rejects an empty `build_username`, a
  `build_password_encrypted` that isn't a `$6$` SHA-512 crypt hash, and a
  `vm_hardware_version` outside {19, 20, 21} at `packer validate` time. PR #54.
- **Goss spec drift guard.** `scripts/check-goss-drift.sh` (run by
  pre-commit) fails if an in-build goss spec and its post-clone twin stop
  asserting the same set of keys, beyond an allowlist of intentional
  differences. PR #58.
- **Publish templates to a Content Library (on by default).** Each `ubuntu-*`
  source now carries a `content_library_destination` block driven by a new
  `vsphere_template_content_library` variable, which **defaults to the ISO
  library `Packer-ISOs`** — so built templates land in the same library as the
  source ISOs. The finished template is published as an **updatable OVF item**
  under a stable, date-free name (`ubuntu-2404-server`, …) so repeat/weekly
  builds update the same library item in place — always-latest — alongside the
  existing dated inventory VM template that `rotate`/`prune` manage. Set the
  variable to a different library name to publish elsewhere, or to `""` to
  disable. In CI it defaults to the `CONTENT_LIBRARY` repo variable; set the
  optional `TEMPLATE_CONTENT_LIBRARY` repo variable to override. The build user
  needs Add/Update library item on the target library.

- **Extras ISO catalogue in `scripts/upload-isos.sh`.** Opt-in via a new
  `EXTRA_ISOS` env var (workflow input: `extra_isos`) listing slugs from
  a curated 30-entry catalogue covering Debian, Rocky/Alma/Oracle, CentOS
  Stream, Fedora Server, VMware Photon, Alpine, Arch, Artix, NixOS, Kali,
  Parrot, Kubuntu/Lubuntu/Mint, Solus, Tiny Core, and Windows Server /
  Client eval images. Pass `all` to iterate every entry. Curated from
  Michael Cade's [iso_contentlib.sh](https://github.com/MichaelCade/2025-vSphere-Homelab/blob/main/iso_contentlib.sh).
  Each ISO is processed strictly serially (download → verify → import →
  delete) so the runner only ever holds one ISO on disk, regardless of
  how many slugs are requested. Checksum verification is honoured for
  publishers that ship a parseable `SHA256SUMS` / `CHECKSUM` file; the
  rest download with a clear "no checksum URL configured" warning rather
  than silently passing. Existing Ubuntu-only flow is unchanged — blank
  `EXTRA_ISOS` is the default, so no existing CI bandwidth or disk
  budget shifts.

### Fixed

- **VMs were built with 1 vCPU.** Every source hardcoded `CPUs = 1` and fed
  the requested count into `cpu_cores`, which only sets cores-per-socket.
  The count now goes to `CPUs`, so server builds get 2 vCPUs and desktop
  builds get 4, as the variables intended. PR #65.
- **Templates landed in the datacenter root folder** instead of `packer`:
  an unset `VSPHERE_FOLDER` secret passed `""` over the HCL default. Now
  defaults to `packer` in CI (PR #51). The same unset-secret footgun is
  closed for `build_username` (PR #54). The smoke test now clones by
  absolute inventory path, which broke once templates moved folders (PR #52).
- **Content Library existence checks in `upload-isos.sh` and
  `vsphere-preflight.sh`.** `govc library.ls /<name>` lists a library's
  *items*, so an empty library looked identical to a missing one. That
  deadlocked `upload-isos.sh`, which tried to create an existing library and
  got a duplicate-name 500. Both scripts now check the library list itself,
  report listing failures instead of reading them as "absent", and match
  names with a here-string instead of `grep -q` (which, under `pipefail`,
  could turn a match into a miss via SIGPIPE). The hints for a failed library
  create now depend on which error was seen, and datastores are listed
  recursively (`govc find -type s`). `.secrets.env.example` now says
  `VSPHERE_ISO_LIBRARY_DATASTORE` must be a datastore name. PR #73 and
  direct commits.
- **`upload-isos.sh` import path.** Fixed the item-name existence check that
  never matched (imports failed with `already_exists`), and a failed import
  now cleans up the downloaded ISO (PR #47). Refreshed 9 extras-catalogue
  URLs that had gone 404 (PR #49).
- **Build metrics step failed with exit 141** (SIGPIPE from
  `packer version | head -1` under `pipefail`) after a successful build. PR #50.
- **Shell-script robustness.** The smoke test's sudo password is now piped
  over stdin instead of embedded in argv. `rc=$?` after a bare command under
  `set -e` was dead code. `df -Pk` stops long device names misparsing free
  space. An unknown ISO version code now fails only that version. The SSH
  hardening drop-in is written idempotently. PR #57.
- **Secret seeder** found `.secrets.env` only when run from the repo root
  (PR #62), crashed on macOS's bash 3.2, and set every repo variable to the
  literal string `-` (PR #63).
- **Pre-commit failed on every run** because `mixed-line-ending --fix=lf`
  rewrote the CRLF-checked-out `seed-github-secrets.ps1`; `*.ps1` is now
  excluded from that hook. PR #73.
- **`firstboot-hostname.service` systemd ordering cycle on 22.04-server.**
  The unit raced into an ordering cycle with `systemd-networkd.service`
  on ~1 in 12 boots — systemd's resolution was to delete the
  `firstboot-hostname.service` start job, so the unit never ran, no
  sentinel was written, `ExecStartPost` never disabled it, and the
  clone-side goss assertions (`hostname.done` exists +
  `firstboot-hostname.service enabled: false`) failed. Tightened the
  unit's scheduling-graph footprint to remove the cycle: added
  `DefaultDependencies=no` (drops the implicit `After=basic.target`
  back-edge through `sockets.target → ssh.socket`), replaced the broad
  `Before=network-pre.target network.target NetworkManager.service
  systemd-networkd.service` with `Before=network-pre.target
  shutdown.target` (network-pre.target transitively orders before the
  other three), added `Conflicts=shutdown.target` to preserve clean
  shutdown ordering, and moved `WantedBy=multi-user.target` →
  `WantedBy=sysinit.target` so the unit is pulled into the early-boot
  phase where the `Before=network-pre.target` ordering actually
  applies. Same pattern that `ssh-host-keygen.service` already used in
  the same file. PR #43.

### Changed

- **Workflow hardening.** The smoke test now runs for each build leg that
  succeeded, instead of being skipped for every leg when one failed. Fork
  PRs no longer run on the self-hosted runner. `GOVC_*` secrets moved out of
  inline `run:` interpolation. `govc` and `packer` are installed through a
  new composite action
  (`.github/actions/install-verified-binary`) that SHA256-verifies against
  the publisher's checksums before any `sudo`. `check-iso-updates`
  permissions are per-job. `upload-isos` joins the `packer-build`
  concurrency group. `resolve-targets` gets a 5-minute timeout. PR #56.
- **Ubuntu ISO references** bumped to the latest point releases. PR #70.
- **GitHub Actions bumps:** `actions/checkout` 6.0.2 → 7.0.1, `actions/cache`
  4.3.0 → 6.1.0. PRs #40, #42, #53, #55, #68.
- **Dependabot commit-message prefix** corrected. The config had
  `prefix: "chore(deps)"` AND `include: "scope"`, which produced
  `chore(deps)(deps): bump foo from x to y` (visible in merged commit
  `55d6a98`). Fix: `prefix: "chore"` — Dependabot's `include: "scope"`
  appends the `(deps)` scope automatically. PR #41.
- **`CONTRIBUTING.md` adds a "Release & change-management policy"
  section** codifying the PR-first rule that takes effect from v1.0.1
  onward. Pre-v1.0.0 direct-to-main is preserved as historical (see
  `[0.9.0]` / `[1.0.0]` entries); from now on fixes, features, and
  dependency / workflow changes open a PR and squash-merge once CI is
  green. Carve-out for release-cut bookkeeping and trivial fixes.
  PR #41.

### Docs

- **README** links the blog-post walkthrough, notes that Windows needs Git
  installed for `gh` to work (PR #64), and documents Windows support and the
  `gh` requirement for the secret seeder (PR #61). Docs aligned with the blog
  style guide (PR #45). `docs/operations.md` scoped-sudoers block for runner
  auto-install corrected.
- **Post-v1.0.1 accuracy pass** — `README.md` stale reference to the
  deleted `templates/{server,desktop}-2604-user-data.pkrtpl` files
  corrected to the shared `templates/{server,desktop}-user-data.pkrtpl`;
  `docs/operations.md` build-retry section rewritten to describe
  `-on-error=abort` (the actual flag) and the downstream cleanup step
  (previous wording mistakenly said `-on-error=cleanup`);
  `docs/operations.md` secrets table gains a `SLACK_WEBHOOK_URL`
  (optional) row matching the workflow's reference;
  `scripts/smoke-test.sh` header comment `SSH_TIMEOUT_SECONDS` default
  corrected `180` → `240` to match the actual default on line 54;
  `.github/workflows/build-templates.yml` pre-build comment block
  corrected to say `-on-error=abort` (was `-on-error=cleanup`).

## [1.0.1] — 2026-06-03

Polish + simplification on top of v1.0.0 — no functional regressions, no
new features. Strips two workarounds that v1.0.0's `source.id: ubuntu-
server-minimal` bypass made redundant, tightens the workflow's retry
budget now that the underlying 26.04 instability is gone, and lands the
rest of the pre-public audit.

### Changed

- **Workflow `MAX_ATTEMPTS` reduced to `2` uniform across all versions;
  per-leg `timeout-minutes` 240 → 180.** The four-attempt budget on
  2604 was belt-and-braces against the (now-fixed) overlay-oops
  probabilistic failure. With v1.0.0's `source.id` bypass the 26.04
  build is deterministic, so attempts 3–4 became dead weight — every
  2604 leg since the bypass landed has hit attempt-1 clean. Two
  attempts and a 3 h cap match the production behaviour of 22.04 /
  24.04 throughout the late-pre-1.0 codebase, give faster regression
  signal if the bypass ever stops working, and remove the per-version
  conditional from the workflow.
- **Workflow `permissions:` blocks tightened.** `build-templates.yml`
  now declares `permissions: contents: read` at the workflow level; the
  read-only workflows (`validate.yml`, `pre-commit.yml`,
  `rotate-templates.yml`, `upload-isos.yml`, `check-iso-updates.yml`)
  either already had it or get it added in this pass. Reduces the blast
  radius of any future workflow-token leak.
- **`SECURITY.md` "Build credentials in clones" rewritten** to describe
  the actual post-finalize posture: SSH password-auth disabled, the
  NOPASSWD sudoers drop-in removed, clones require the user's password
  for sudo and accept SSH only via public-key auth. The previous
  wording understated what `finalize.sh` already does. The stray
  PowerShell reference (Linux-only repo) and a confused NOPASSWD aside
  cleaned up at the same time.
- **`docs/operations.md` corrected.** Four phantom secrets that don't
  exist in the workflow (`VSPHERE_ISO_DATASTORE` and three
  `UBUNTU_*_ISO_PATH` entries) removed from the secrets table;
  `ADMIN_USERNAME` and `ADMIN_GITHUB_USER` added to match
  `build-templates.yml`; "Three of the workflows" → "Four"; the Python
  yaml-load defensive note rewritten; depersonalised actor example.
- **`CONTRIBUTING.md` adds a "If you're forking" section** listing the
  files that hard-code `jameskilbycloud` so a fork can search-and-
  replace them in one go (README badge URLs, `.github/CODEOWNERS`,
  `SECURITY.md` contact, this file's history links).
- **`README.md` accuracy pass.** Project-structure tree expanded to
  list every script and goss spec plus the top-level governance docs
  (CHANGELOG / CONTRIBUTING / SECURITY / LICENSE etc.); specs table
  corrected (`vm_hardware_version: 21`, RAM column reads
  "4 GB (all server variants)"); Packer floor 1.10.0 → 1.14.0;
  admin secrets row added; 26.04 codename Plucky Puffin → Resolute
  Raccoon; removed the toram / RAM rationale note that no longer
  matched the code.

### Removed

- **`toram` boot param and `server_2604_ram_mb` variable override.**
  Both were added during the 26.04 debugging arc on the hypothesis
  that the `ovl_iterate_merged` oops was triggered by squashfs read
  pressure or memory pressure. Two test-branch runs with each removed
  in turn (26842096585 with `toram` stripped, 26848137009 with the RAM
  override stripped) showed clean attempt-1 success in 23–23.7 min,
  confirming the v1.0.0 `source.id` bypass eliminated the trigger
  entirely. The shared `server_ram_mb` default (4 GB) now covers all
  server variants.
- **`overlay.metacopy=off overlay.redirect_dir=off` kernel cmdline
  params from the 26.04 boot command.** Test run 26864852257 confirmed
  a clean attempt-1 success with both removed. The bypass route
  doesn't go through the kernel overlay layer at all, so disabling its
  metacopy / redirect-dir features had nothing left to protect. The
  `ipv6.disable=1` param stays — it addresses a different bug class
  (subiquity's Network observer entering a `_send_update: CHANGE
  ens33` loop on IPv6 address-change events) that has nothing to do
  with the curtin overlay.
- **Dead bypass-trace code in `templates/server-user-data.pkrtpl` and
  `templates/desktop-user-data.pkrtpl`.** The instrumentation that
  routed the early-command probe through subiquity's debug log and
  systemd journal was kept for one release in case the bypass needed
  re-tracing; both routes were superseded by the probe that writes
  `/var/log/installer/resolute-probe.txt`. Net diff: −171 / +47 lines
  across the two templates. The probe itself stays as forensic
  capacity for the next surprise.
- **Run-IDs, commit SHAs, and PR refs from code comments.** They date
  the comments and don't help a future reader — the explanatory
  history lives in commit messages, this CHANGELOG, and release notes.

### Fixed

- **`build-templates.yml` retry-decision log-scan byte-diff bug.** The
  retry loop used `tail -c $((after_bytes - before_bytes)) <log>` to
  read only what the latest attempt added. Packer truncates the file
  named in `PACKER_LOG_PATH` on every invocation, so on attempt 2 the
  file is the same size as on attempt 1 and `attempt_bytes ≈ 0`,
  making the regex match an empty string and the script give up after
  one attempt. The scan now uses `tail -n 200 <log>`. Silent symptom of
  the bug: builds presented as `MAX_ATTEMPTS=4` actually behaved as
  `=2` — fortuitously the value `MAX_ATTEMPTS=2` is now reduced to in
  this release.

## [1.0.0] — 2026-06-02

First fully-green end-to-end release. All six Ubuntu LTS templates
(22.04 / 24.04 / 26.04 × server / desktop) build deterministically and
pass post-publish clone smoke tests. Validated across two consecutive
full-matrix runs at this SHA (26800495554 + 26805031992).

The headline here is the structural fix for the 26.04 build, which was
probabilistic (~50% per attempt) throughout the late-pre-1.0 codebase.
See the `Fixed` block below for the root-cause write-up.

### Fixed

- **26.04 OverlayFS kernel oops in curtin's rootfs-extract step — restored
  the workaround that PR #37 ("strip back to first principles") removed.**
  Build run 26602320872 (2026-05-28) hit a kernel oops in
  `ovl_iterate_merged` during subiquity's
  `Install/curtin_install/run_curtin_step/cmd-install/stage-extract` step,
  with `note: rsync[NNNN] exited with irqs disabled` on the console.
  This is the SAME bug the 2026-05-10 known-good notes documented and
  worked around with `overlay.metacopy=off overlay.redirect_dir=off` on
  the live-installer boot command — PR #37 removed those kernel params
  on the hypothesis that the subiquity `_send_update` loop was the only
  real bug, but the OverlayFS oops is independent and fires on its own
  cadence. Confirmed by console-screenshot in run 26602320872: the trace
  has nothing to do with subiquity's network module, it's deep in
  OverlayFS's iterate-merged codepath inside curtin's image-extract.
  Re-added the two strictly-required `overlay.metacopy=off
  overlay.redirect_dir=off` params on both 26.04 source blocks, sitting
  before the `---` separator alongside the existing `ipv6.disable=1` so
  both apply only to the live installer (not the installed OS). The
  older `overlay.index=off overlay.nfs_export=off` pair was defensive
  overkill in the original workaround and stays gone.
- **26.04 subiquity `_send_update: CHANGE ens33` loop — root cause and
  upstream-documented fix found.** Added `ipv6.disable=1` to the boot
  command (positioned before the `---` separator so it applies only to
  the live installer, not the installed OS). The loop is triggered by
  IPv6 address-change events firing as netlink CHANGE events;
  subiquity's network observer processes each one and re-triggers
  another, looping until `ssh_timeout`. Disabling IPv6 at the kernel
  level in the live installer removes the event source entirely.
  Reference: Launchpad question 698383
  (https://answers.launchpad.net/ubuntu/+source/ubiquity/+question/698383)
  reports the identical pattern (`_send_update: CHANGE ens<N>` flood)
  and the same workaround. Applied uniformly to 22.04 / 24.04 / 26.04
  boot commands for consistency; 22/24 weren't observed hitting the
  loop in production but the kernel param is harmless on those
  versions and keeps the boot command identical across versions.

### Changed

- **26.04 stripped back to first principles.** A week of layered
  workarounds (overlay kernel disables, snap-seed bypass, defensive boot
  command, RAM bump, settle wait, diag poller, three different netplan
  attempts) all turned out to be solving the wrong problems. The
  console-screenshot evidence proves the real bug is subiquity 26.04's
  Network module entering an infinite `_send_update: CHANGE ens33` loop
  on ~50% of attempts, regardless of autoinstall network configuration.
  Nothing we can do from autoinstall fixes it.
  - **Deleted**: `templates/server-2604-user-data.pkrtpl` and
    `templates/desktop-2604-user-data.pkrtpl` (now use the same shared
    `server-user-data.pkrtpl` / `desktop-user-data.pkrtpl` as 22.04 /
    24.04).
  - **Deleted**: `server_2604_ram_mb` variable. 26.04 server now uses the
    shared `server_ram_mb` default (4 GB).
  - **Deleted**: `server_2604_ssh_timeout` / `desktop_2604_ssh_timeout`
    locals. 26.04 uses the same `ssh_timeout` / `desktop_ssh_timeout` as
    other versions.
  - **Reverted**: 26.04 boot command — back to the standard
    `c<wait2>` / `linux /casper/vmlinuz --- autoinstall ds=nocloud` form
    used by 22.04 / 24.04. Dropped the double-spacebar, the
    overlay.metacopy/redirect_dir/index/nfs_export kernel disables, and
    `boot_keygroup_interval=100ms`.
  - **Removed from workflow**: 10-minute "settle wait" step
    (cluster-pressure hypothesis disproved), diagnostic poller step
    (data didn't help us; screenshots did).
  - **Removed from workflow**: SSH-timeout no-retry guard. With the
    90m fail-fast cap, retrying is affordable and probabilistic flake is
    exactly what retries are for. Both `Timeout waiting for SSH` and
    `Timeout waiting for IP` now retry once.
  - **Kept**: matrix split (PR #33 — 26.04 server + desktop are their
    own jobs, real reliability win), 90m fail-fast (PR #36), screenshot
    capture (PR #31), `-on-error=abort` for live failing VMs (PR #32).
- **ssh_timeout reduced from 120–180m to a flat 90m across all sources.**
  A healthy install reaches SSH in 5–15 min; anything still waiting at
  90m is hung (subiquity `_send_update` CHANGE loop, kernel oops in
  image-extract, etc.) and will not recover by waiting longer. Burning
  3h on a known-hung VM blocks the self-hosted runner and delays the
  diagnostic screenshot. Capping at 90m gets the failure signal back
  ~2× faster on the recurring 26.04 hang.

### Fixed

- **26.04 autoinstall `network:` section removed entirely; netplan now
  written via late-commands.** PR #34 (ens33-by-name) failed to fix the
  `_send_update: CHANGE ens33` loop — run 26411619708's 26.04-server
  hung 3h 17m with the *identical* screenshot pattern as before. The
  trigger isn't the netplan config (match vs name); it's subiquity's
  network observer subscribing to kernel netlink events for any
  interface, regardless of what we configure. Each CHANGE event fires
  `_send_update`, which appears to re-apply netplan, which triggers
  another kernel CHANGE event — infinite loop. By omitting `network:`
  from autoinstall, subiquity has no netplan to apply, and writing
  `/target/etc/netplan/01-ens33.yaml` in late-commands gives the
  installed OS the same DHCP config without going through subiquity's
  network module at install time.
- **26.04 user-data network config switched from `match: driver: vmxnet3`
  to `ens33` by name + `optional: true`.** Ground-truth screenshot from
  run 26397034336 (the new console-screenshot-on-failure step finally
  caught a live failing VM) showed subiquity's Network module stuck in
  an infinite `_send_update: CHANGE ens33` loop — the screen entirely
  full of `start:`/`finish:` log lines and a kernel warning about
  `drm_fb_helper_damage_work` hogging CPU from the log volume. The
  install pipeline ran ~6 min then this loop captured subiquity for the
  full `ssh_timeout` window. The `match: driver: vmxnet3` form (working
  fine on 22.04 / 24.04) intermittently triggers the loop on 26.04;
  naming the interface directly removes the trigger. Same fix in both
  server-2604 and desktop-2604 user-data templates.
- **26.04 in `all-linux` / `all` split into two separate matrix jobs.**
  Combining `2604-server` and `2604-desktop` in a single Packer
  invocation poisoned the desktop build: server completed fine, then
  desktop's install ran ~6 min and went idle (CPU cliff from ~2.4 GHz
  to 47 MHz, guest memory released from 6 GB to 81 MB, `bootTime`
  unchanged, hostname stuck at the live-installer default) until
  `ssh_timeout` exhausted at 3 h. Standalone `2604-desktop` in a fresh
  Packer process succeeds in ~24 min (verified run 26387407410). Same-
  process state leak in the vsphere-iso plugin is the suspected
  mechanism. PR #26 attempted to address the same symptom by going
  `parallel=1` within the combined entry but kept them in the same
  Packer process — that didn't fix it. Splitting into two matrix jobs
  gives each its own runner-side Packer process. PR #26's `parallel=1`
  exception no longer applies (each split entry is a single-target
  build) and the matrix comment is cleaned up to reflect the new
  understanding.
- 26.04-server: bumped default RAM from 4 GB to 8 GB via the new
  `server_2604_ram_mb` variable. At 4 GB, subiquity's snap-seeding step
  on 26.04 hangs intermittently — the install never reaches the
  post-seed reboot, and Packer's "Waiting for SSH" burns the full
  `ssh_timeout` budget. Suspected memory-pressure deadlock in
  subiquity's headless chroot when D-Bus-using snap postinsts run. The
  shared `server_ram_mb` default (4 GB) is unchanged for 22.04 / 24.04.

### Security

- **Templates no longer ship with build-only knobs.** A new
  `scripts/finalize.sh` provisioner runs after `vmtools.sh` and before
  `goss-validate.sh`, removing `/etc/sudoers.d/90-packer-${user}` (the
  NOPASSWD sudo entry) and `/etc/ssh/sshd_config.d/10-packer-pwauth.conf`
  (the `PasswordAuthentication yes` drop-in). Clones now require the
  user's password for sudo and accept SSH only via public-key auth (the
  Ubuntu 22.04+ default). `goss/server.yaml` flipped to assert these
  files are absent post-finalize.
- **Ephemeral per-build SSH keypair** generated by the workflow before
  each `packer build` run, injected into autoinstall via the new
  `build_ssh_authorized_keys` variable, and used by Packer via
  `build_ssh_private_key_file`. Keypair is wiped at job end. Plaintext
  passwords are no longer on the SSH path. `build_password` is still
  required because autoinstall hashes it for the user account and
  `shutdown_command` uses it for `sudo -S`.
- **GitHub Actions SHA-pinned.** All `actions/*` references replaced
  with commit-SHA pins (`actions/checkout@<sha> # v6` etc.). A
  compromised tag can no longer rewrite an action under the pipeline's
  feet. Dependabot bumps both the SHA and the trailing version comment
  natively.
- **Self-hosted runner privilege scoped down.** README setup now
  recommends pre-installing Packer / xorriso / govc as root one-time so
  the runner needs no sudo at all during normal operation. A
  command-scoped sudoers entry (not blanket NOPASSWD ALL) is documented
  as a fallback for users who want the auto-install paths to keep
  working.

### Added

- **Goss smoke tests** run as the last provisioner step on every build,
  asserting post-build state before Packer converts the VM to a template.
  If goss fails the build fails and the lifecycle prune step never runs,
  so a broken template cannot replace a known-good one. Spec files in
  `goss/` (server.yaml + desktop.yaml, with desktop extending server via
  gossfile). `build_username` is threaded into the spec via
  `--vars-inline` so the sudoers-file assertion tracks whatever you
  configured. The goss binary and spec are removed from the VM after
  validation, so they don't ship in the produced template.
- **Build retries on transient failures.** `packer build` is now wrapped
  in a one-retry loop with 60s backoff. Retry decision is driven by
  pattern-matching the Packer log: transient-looking patterns
  (`connection refused`, `i/o timeout`, `tls handshake`, etc.) trigger
  a single retry; everything else fails immediately so real bugs aren't
  masked. Tunable via the `MAX_ATTEMPTS` env var (default 2).
- Build metrics. After every successful `packer build`, the workflow emits
  `build-metrics-<label>-<run>.json` (90-day artifact, schema_version: 1)
  with duration, packer + plugin versions, GitHub run/actor/event/sha,
  and the embedded Packer manifest. The same data is rendered to
  `$GITHUB_STEP_SUMMARY` so it appears in the run UI. `setup.sh` also
  writes `/var/log/packer-build-info.json` (kernel, OS, package count,
  capture timestamp) and `/var/log/packer-package-list.txt` (full
  `dpkg -l` snapshot) into the produced template, so any clone can be
  inspected post-deploy for what was installed at template-build time
  and what has drifted since.
- Per-clone hostname uniquification via a `firstboot-hostname.service`
  oneshot systemd unit installed by `setup.sh`. Each clone boots with
  `<template-hostname>-<6-hex-suffix>` (e.g.
  `ubuntu-2604-server-3a4f5b`), where the suffix is the last six hex
  characters of the vSphere VM UUID (`/sys/class/dmi/id/product_uuid`).
  Stable across reboots of the same VM, unique across clones — eliminates
  the duplicate-hostname collision when multiple clones boot on a shared
  network. Runs once, gated by a sentinel at
  `/var/lib/packer-firstboot/hostname.done`, then disables itself.
- Pre-commit hook configuration in `.pre-commit-config.yaml`. Local install:
  `brew install pre-commit && pre-commit install`. Hooks run on every
  commit:
  - `packer fmt` (local hook, no third-party dep) — keeps HCL formatted.
  - `shellcheck` (via `shellcheck-py`) — `--severity=warning`, scoped to
    `scripts/*.sh`.
  - `yamllint` — relaxed rules tuned to the existing GitHub Actions style
    (configured in `.yamllint.yml`).
  - `gitleaks` — secrets scan on staged diff.
  - Standard hygiene hooks: trailing-whitespace, end-of-file-fixer,
    check-merge-conflict, check-added-large-files (max 500 KB),
    check-case-conflict, mixed-line-ending.
- New `.github/workflows/pre-commit.yml` workflow runs the same hook set
  on every PR via `pre-commit/action@v3.0.1`, so PRs are checked even if
  the contributor didn't `pre-commit install` locally.
- **Post-publish smoke test job** in `build-templates.yml`. After every
  successful build the new `smoke` job (one matrix entry per template)
  clones the just-built template, powers it on, injects an ephemeral
  ed25519 pubkey via the VMware Tools Guest Operations API (since
  `finalize.sh` disables SSH password auth on the template), SSHes in,
  re-runs `goss-validate.sh` against the spec under `sudo`, then
  destroys the clone in an `EXIT` trap. Closes the regression-class gap
  that the in-build goss can't see — first-boot oneshot ordering,
  cloud-init neutralisation breakage, open-vm-tools surviving the
  template conversion. A smoke failure marks the workflow run red.
  Implementation: `scripts/smoke-test.sh`.
- **`check-iso-updates.yml` workflow.** Weekly cron on Monday 06:00 UTC
  (plus manual dispatch). Compares the live-server ISO filename
  hardcoded in `scripts/upload-isos.sh` against the latest filename in
  `releases.ubuntu.com/<v>/SHA256SUMS`; on drift, rewrites every
  reference across tracked files via `git grep -l` + `perl -i`, pushes
  an `iso-bump-YYYYMMDD` branch, opens a PR with a summary table, and
  dispatches `upload-isos.yml` against the new branch so the ISO lands
  in the Content Library before merge. Detection runs on
  `ubuntu-latest` (single `curl` per version — no vSphere contact
  needed). Implementation: `scripts/check-iso-updates.sh`.
- **`rotate-templates.yml` workflow.** Monthly cron on the 1st at 03:00
  UTC (plus manual dispatch with `retain` / `name_pattern` / `dry_run`
  inputs). Prunes every `(version, role)` group in one pass,
  independent of the build cadence so old templates are removed even
  during quiet weeks. Shares the `packer-build` concurrency group with
  `build-templates.yml` so a scheduled rotation queues behind any
  in-flight build. The pruning logic was extracted from the in-build
  step into `scripts/prune-templates.sh` so both call sites share one
  implementation.
- **Packer plugin cache in `validate.yml`** via `actions/cache@v4`
  keyed on `hashFiles('packer.pkr.hcl')`. On cache hit `packer init`
  is a near no-op (~5 s saved per PR validation).
- **Status badges** at the top of the README for all five workflows
  (`build-templates`, `validate`, `pre-commit`, `check-iso-updates`,
  `rotate-templates`).
- **`docs/operations.md`** — operator reference split out of the
  README. Covers self-hosted runner setup, required vSphere + GitHub
  Actions permissions, per-workflow detail, build lifecycle (smoke +
  retention), and troubleshooting. README is now focused on quick
  reference + the GitHub-only deploy path; deep operator material
  lives in the new doc.
- **`CODE_OF_CONDUCT.md`** (Contributor Covenant 2.1) — required-ish
  for a polished public repo.

### Changed

- **README rewritten around a "Deploy from scratch — GitHub-only" path.**
  Replaces the previous six-step local-flavoured Quick start (`make
  init`, edit `pkrvars.hcl`, `openssl passwd`, `make upload-isos`,
  `make validate`, `make build`) with a seven-step GitHub web UI flow
  covering fork, Actions permissions, runner registration, secrets,
  optional variables, ISO seed, first build. Calls out the two genuine
  prerequisites outside GitHub (vCenter user + privileges, runner VM)
  up front. The local-build commands move to a "Running builds
  locally" section further down the doc, framed as the development
  alternative rather than the primary path.
- **Default template retention dropped from 4 to 2** (current + one
  rollback target). Configurable via the `TEMPLATE_RETENTION_COUNT`
  repository variable.
- **In-build prune step refactored to call the shared
  `scripts/prune-templates.sh`** rather than duplicating the logic
  inline in `build-templates.yml`.

### Fixed

- **`prune-templates.sh` no longer crashes on empty `by_group`** under
  `set -u`. When every matched VM is a non-template (typically a
  mid-build WIP from an in-flight run), the script now exits cleanly
  with "no templates to prune" rather than aborting with
  `by_group: unbound variable`. Tracks non-emptiness via an explicit
  sentinel counter so `${#assoc[@]}` / `${!assoc[@]}` is never invoked
  on a potentially-empty associative array. Also distinguishes
  "vm.info returned nothing" from "really not a template" in the skip
  log so an inspector can tell which case applies.

### Removed

- **`draft-post-review.md`** and **`build-monitor-status.md`** (repo
  root). Internal scratch files — a blog-post review and a Cowork
  session status report — that weren't referenced from anywhere.
- **`feature/windows-support`** remote branch (0 ahead of main, 46
  behind — no unique content).
- **`feat/windows-templates`** remote branch. Its one commit
  (`2be77c2` "kill unattended-upgrades in early-commands before
  desktop install") was already on main via the squashed commit
  `8334922` ("fix desktop unattended-upgrades deadlock").

## [0.9.0] — 2026-05-10

> **Note.** This section was originally written as `[1.0.0] — 2026-05-10` —
> a pre-public "first green run" milestone that was never cut as a git tag.
> The `v1.0.0` tag actually shipped on 2026-06-02 (see the `[1.0.0]` entry
> above) and carries the post-investigation overlay-oops fix plus the
> clone-side NetworkManager and SSH-banner-probe fixes. This entry is
> retained under `0.9.0` so the older history is preserved without two
> headings claiming the same version.

First green Linux-only pipeline run. All six Ubuntu LTS templates
(22.04 / 24.04 / 26.04 × server / desktop) built green on a single Packer
run, but the 26.04 build was still probabilistic (~50% per attempt); see
the `[1.0.0]` entry above for the structural fix.

### Added

- Ubuntu 22.04 LTS server and desktop templates.
- Ubuntu 24.04 LTS server and desktop templates.
- Ubuntu 26.04 LTS server and desktop templates with version-specific
  hardening (forked user-data templates, kernel boot params for OverlayFS
  oops, snap-seed suppression, additional firewall unit masks).
- GitHub Actions pipeline: `validate.yml` (PR check), `build-templates.yml`
  (manual + weekly cron, self-hosted runner), `upload-isos.yml` (manual ISO
  upload to vSphere Content Library).
- Template lifecycle pruning — retain N most-recent templates per
  `(version, type)` group; configurable via repo variables.
- `make secrets` helper to push `variables.pkrvars.hcl` values to GitHub
  Actions secrets in one step.
- SSH host key regeneration on first boot of cloned VMs via a oneshot
  systemd unit (works around socket-activated SSH on 22.04+).
- Machine-id preservation through the install reboot so Packer's SSH retry
  reaches the same DHCP lease, then truncation in `setup.sh` so each clone
  gets a fresh ID.
- Cloud-init neutralisation via `datasource_list: [None]` (intentionally
  not `cloud-init.disabled`, which breaks 24.04 networking).
- Slack success / failure notifications.
- Orphan-VM cleanup on workflow cancellation or failure.

### Removed

- Windows build support (Windows Server 2022 / 2025 / Windows 10).
  Preserved on the `feature/windows-support` branch for future
  reintroduction. The Linux-only main is simpler to maintain in isolation.

### Security

- LICENSE (MIT) and SECURITY.md added.

[Unreleased]: https://github.com/jameskilbycloud/packer/compare/v2.0.0...HEAD
[2.0.0]: https://github.com/jameskilbycloud/packer/compare/v1.0.1...v2.0.0
[1.0.1]: https://github.com/jameskilbycloud/packer/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/jameskilbycloud/packer/releases/tag/v1.0.0
[0.9.0]: https://github.com/jameskilbycloud/packer/blob/main/CHANGELOG.md#090--2026-05-10
