# Packer — vSphere Templates

## Quality checks

[![Build Packer Templates](https://github.com/jameskilbycloud/packer/actions/workflows/build-templates.yml/badge.svg)](https://github.com/jameskilbycloud/packer/actions/workflows/build-templates.yml)
[![Validate](https://github.com/jameskilbycloud/packer/actions/workflows/validate.yml/badge.svg)](https://github.com/jameskilbycloud/packer/actions/workflows/validate.yml)
[![Pre-commit](https://github.com/jameskilbycloud/packer/actions/workflows/pre-commit.yml/badge.svg)](https://github.com/jameskilbycloud/packer/actions/workflows/pre-commit.yml)
[![Check ISO updates](https://github.com/jameskilbycloud/packer/actions/workflows/check-iso-updates.yml/badge.svg)](https://github.com/jameskilbycloud/packer/actions/workflows/check-iso-updates.yml)
[![Rotate templates](https://github.com/jameskilbycloud/packer/actions/workflows/rotate-templates.yml/badge.svg)](https://github.com/jameskilbycloud/packer/actions/workflows/rotate-templates.yml)

Automated golden-image pipeline that builds Ubuntu VM templates directly in vSphere using [HashiCorp Packer](https://www.packer.io/). Supports three Ubuntu LTS versions (22.04, 24.04, 26.04) with server and desktop variants, plus a Xubuntu (Xfce) desktop for 24.04: seven templates in total, all driven from GitHub Actions.

📖 **Walkthrough:** [Automating vSphere Golden Images with Packer and GitHub Actions](https://jameskilby.co.uk/2026/04/packer-vsphere-golden-images/) — the why, the design, and the 26.04 install fixes I had to find along the way.

---

## How it works

```text
Upload ISOs ──► packer init ──► packer build ──► vSphere Template
(upload-isos.sh)                (vsphere-iso)    (ready to clone)
```


1. **ISO upload** — `scripts/upload-isos.sh` downloads Ubuntu ISOs from `releases.ubuntu.com`, verifies their SHA256 checksums, and imports them into a vSphere Content Library.
2. **Packer build** — the `vsphere-iso` builder boots a VM from the ISO and attaches a secondary CD (labelled `cidata`) carrying the cloud-init autoinstall `user-data`.
3. **Provisioning** — shell provisioners run `setup.sh` / `vmtools.sh` (and `desktop.sh` for desktop variants) inside the VM.
4. **Template conversion** — the finished VM is converted to a vSphere template in-place.

Autoinstall configuration is rendered at build time via HCL's `templatefile()` function, so credentials are injected from your variables file rather than baked into static files.

---

## Prerequisites

| Tool | Minimum version | Notes |
|---|---|---|
| [Packer](https://developer.hashicorp.com/packer/install) | 1.14.0 | `brew install packer` or download binary. Matches the `required_version` in `packer.pkr.hcl`. |
| [govc](https://github.com/vmware/govmomi/releases) | any recent | Required for ISO upload only |
| [GitHub CLI (`gh`)](https://cli.github.com) | any recent | For the bulk secret seeder (`scripts/seed-github-secrets.{sh,ps1}`) and the `check-iso-updates` workflow. `brew install gh` / `winget install GitHub.cli`. Run `gh auth login` (repo admin) before seeding. **On Windows, also install [Git for Windows](https://git-scm.com/download/win)** — `gh` shells out to Git to detect the current repo, so without it the seeder's `gh secret set` fails; it also provides Git Bash for the `.sh` seeder. (Or pass `-Repo owner/name` to skip repo detection.) |
| curl | any | ISO download |
| sha256sum / shasum | any | Checksum verification (pre-installed on Linux/macOS) |
| vCenter | 7.0+ | ESXi standalone also works with minor config changes |

Your Packer runner needs outbound reach to the vCenter API (port `443`) and the VM's SSH port (`22`) on the VM network during the build.

---

## Project structure

```text
packer/
├── README.md                       # This file
├── CHANGELOG.md                    # Release-by-release change record
├── CONTRIBUTING.md                 # PR + issue conventions
├── SECURITY.md                     # Disclosure policy + known posture
├── LICENSE                         # MIT
│
├── packer.pkr.hcl                  # Plugin requirements (vsphere ~> 2.3.0, pinned)
├── variables.pkr.hcl               # All variable declarations + defaults
├── locals.pkr.hcl                  # Shared locals: build_date, ssh_timeout
├── data.pkr.hcl                    # Content Library ISO lookups (one data source per release)
│
├── ubuntu.pkr.hcl                  # All 3 LTS releases: server + desktop sources (+ Xubuntu on 24.04) and builds
│
├── templates/
│   ├── server-user-data.pkrtpl     # Cloud-init autoinstall (server, all versions)
│   └── desktop-user-data.pkrtpl    # Cloud-init autoinstall (desktop, all versions)
│
├── scripts/
│   ├── upload-isos.sh              # Download ISOs → Content Library (called by upload-isos.yml)
│   ├── download.sh / download.ps1  # Download + verify an ISO locally (menu or flags; bash or PowerShell)
│   ├── iso-catalog.json            # ISO catalogue for download.sh / download.ps1
│   ├── check-iso-updates.sh        # Detect new Ubuntu point releases; --apply rewrites refs
│   ├── check-tool-updates.sh       # Detect a newer vsphere plugin / pre-commit hooks / runner tools
│   ├── vsphere-preflight.sh        # Fast pre-build health check (vCenter, datastore, library)
│   ├── lint-user-data.sh           # Render *-user-data.pkrtpl + `cloud-init schema` validate
│   ├── setup.sh                    # Post-install: upgrade, SSH hardening, host key wipe
│   ├── desktop.sh                  # Desktop-only: GNOME or Xubuntu (DESKTOP_FLAVOUR) install + netplan rewrite
│   ├── vmtools.sh                  # Verify / install open-vm-tools
│   ├── finalize.sh                 # Last provisioner: remove build-time pwauth + sudoers drop-ins
│   ├── goss-validate.sh            # Goss smoke runner (in-build + post-publish)
│   ├── smoke-test.sh               # Clone just-built template, boot, re-run goss
│   ├── promote-template.sh         # After smoke passes: rename candidate-<name> to its real name
│   ├── promote-library-item.sh     # After smoke passes: swap <item>-candidate in as the live library item
│   ├── prune-templates.sh          # Retention policy: keep last N per (version, type)
│   ├── quarantine-template.sh      # Rename a failing template aside instead of destroying it
│   ├── packer-build-retry.sh       # CI: packer build with one retry on a transient failure
│   ├── destroy-build-vms.sh        # CI: destroy a failed build's VM (never a template)
│   ├── capture-vm-screenshots.sh   # CI: console PNG of a failed build's VM
│   ├── clear-stale-candidates.sh   # CI: drop leftover <item>-candidate library items
│   ├── check-goss-drift.sh         # Pre-commit: in-build and clone goss specs keep the same assertions
│   └── seed-github-secrets.{sh,ps1} # Bulk-set repo secrets + variables from .secrets.env
│
├── goss/
│   ├── server.yaml                 # In-build assertions for server templates
│   ├── desktop.yaml                # In-build assertions for desktop templates (gossfile-includes server.yaml)
│   ├── xubuntu.yaml                # In-build assertions for the Xubuntu template (gossfile-includes server.yaml)
│   ├── server-clone.yaml           # Post-publish smoke assertions on a server clone
│   ├── desktop-clone.yaml          # Post-publish smoke assertions on a desktop clone
│   └── xubuntu-clone.yaml          # Post-publish smoke assertions on a Xubuntu clone
│
├── tests/                          # bats tests for the vSphere scripts
│   ├── *.bats                      # One file per script (`bats tests` to run)
│   └── bin/                        # Fake govc and packer the tests put on PATH
│
├── docs/
│   ├── operations.md               # Operator reference: runner, perms, workflows, troubleshooting
│   └── github-actions-flow.excalidraw # Workflow diagram
│
├── manifests/                      # Build manifests written here after each run (JSON gitignored)
│
├── .pre-commit-config.yaml         # Pre-commit hook chain (shellcheck, yamllint, gitleaks, packer-fmt, goss-drift)
├── .yamllint.yml                   # yamllint rules
├── .secrets.env.example            # Template for the secret seeders
│
└── .github/
    ├── CODEOWNERS                  # Review routing
    ├── ISSUE_TEMPLATE/             # Bug / feature / config
    ├── pull_request_template.md
    ├── dependabot.yml              # Weekly GitHub Actions updates
    ├── actions/install-verified-binary/ # Checksum-verified packer / govc install
    └── workflows/
        ├── validate.yml            # PR fmt + packer validate
        ├── pre-commit.yml          # Pre-commit hooks (gitleaks, yamllint, shellcheck, …)
        ├── tests.yml               # bats tests for the scripts (GitHub-hosted, no vSphere)
        ├── build-templates.yml     # Packer build + post-publish smoke + prune
        ├── upload-isos.yml         # ISO uploads, manual + auto-dispatched
        ├── check-iso-updates.yml   # Mon 06:00 UTC: bump PR + auto-upload on drift
        ├── check-tool-updates.yml  # Mon 06:30 UTC: plugin + hook bump PR, runner-tools issue
        └── rotate-templates.yml    # 1st of month 03:00 UTC: prune all groups
```

Packer combines all `.pkr.hcl` files in the root into a single build graph; the `build-templates` workflow targets a specific source with `-only=`.

---

## Deploy from scratch — GitHub-only

Every step happens in the GitHub web UI, your vCenter, or a single self-hosted runner VM. No local checkout, no local Packer install, no credentials file on a workstation.

### Prerequisites (one-time, outside GitHub)

Four things must exist before GitHub can drive the pipeline:

1. **A dedicated vCenter SSO user** (e.g. `packer@vsphere.local`) with the privileges listed in [docs/operations.md → vSphere](docs/operations.md#vsphere). `Administrator` works for first-time setup; the minimum role is more restrictive. Grant the role at the Datacenter (or Cluster) level with **Propagate to children**, and separately at the Content Library that will hold the ISOs.
2. **A small Ubuntu VM inside your vSphere network** to host the GitHub self-hosted runner (~2 vCPU / 4 GB RAM / 20 GB disk). The runner dials *out* — no inbound firewall rules needed — but it does need outbound 443 to `github.com` + `*.actions.githubusercontent.com`, outbound 443 to your vCenter, and outbound 22 to the VM network so Packer can SSH into builds and the smoke test can SSH into clones. `curl`, `git`, `python3`, and `perl` should be on PATH (default on Ubuntu Server).
3. **DHCP on the target VM network.** Packer-built VMs come up via DHCP — the autoinstall config doesn't pin static IPs. The smoke test also relies on the cloned VM getting a DHCP lease so VMware Tools can report an IP back. If you only have static addressing available, switch to a network with DHCP for builds (templates clone fine onto static-IP networks afterwards).
4. **Admin access to the GitHub repo where the pipeline runs.** You need Settings access to add secrets, register the runner, toggle workflow permissions, and trigger workflow dispatches. A user account with the **Maintain** role is enough; **Admin** is needed for Org-level runner registration.

### 1. Fork the repo

Click **Fork** on github.com. The workflows ship with the repo so they're enabled immediately on your copy.

### 2. Enable GitHub Actions permissions

**Settings → Actions → General → Workflow permissions:**

- Set to **Read and write permissions**
- Tick **Allow GitHub Actions to create and approve pull requests**

Without these, `check-iso-updates` and `check-tool-updates` can't open their weekly bump PRs or auto-dispatch the upload. See [docs/operations.md → GitHub Actions permissions](docs/operations.md#github-actions) for the per-workflow detail.

### 3. Register the self-hosted runner

**Settings → Actions → Runners → New self-hosted runner.** GitHub displays a setup script — paste it into a terminal on the runner VM from the prerequisites.

For zero-sudo operation, also pre-install `packer`, `xorriso`, and `govc` as root one time on the runner. The exact commands are in [docs/operations.md → Setting up the runner](docs/operations.md#setting-up-the-runner). The workflows skip the install steps if these binaries are already on PATH.

### 4. Add repository secrets

**Settings → Secrets and variables → Actions → New repository secret.** Paste each value. The full reference (every secret + which workflow uses it) is in [docs/operations.md → GitHub Secrets](docs/operations.md#github-secrets). Minimum:

> **Faster:** seed every secret and variable in one shot from a local file instead of pasting them — copy `.secrets.env.example` to `.secrets.env`, fill it in, and run `bash scripts/seed-github-secrets.sh` (Linux/macOS/Git Bash/WSL) or `pwsh scripts/seed-github-secrets.ps1` (Windows). Requires the [GitHub CLI](https://cli.github.com) signed in with `gh auth login` (repo admin). See [docs/operations.md → GitHub Secrets](docs/operations.md#github-secrets).

| Category | Secrets |
|---|---|
| vCenter connection | `VSPHERE_SERVER`, `VSPHERE_USER`, `VSPHERE_PASSWORD`, `VSPHERE_DATACENTER`, `VSPHERE_CLUSTER` (or `VSPHERE_HOST`), `VSPHERE_DATASTORE`, `VSPHERE_NETWORK`, `VSPHERE_FOLDER`, `VSPHERE_ISO_LIBRARY_DATASTORE` (upload only) |
| Build credentials | `BUILD_USERNAME`, `BUILD_PASSWORD`, `BUILD_PASSWORD_ENCRYPTED` |
| Optional (admin account on built images) | `ADMIN_USERNAME`, `ADMIN_GITHUB_USER` — leave unset to skip admin-user creation in `setup.sh` |
| Optional (notifications) | `SLACK_WEBHOOK_URL` (build success / failure messages) |
| Optional (VMC smoke test) | `SMOKE_SSH_PUBLIC_KEY`, `SMOKE_SSH_PRIVATE_KEY` — an SSH keypair for the post-publish smoke test. **Required on VMware Cloud on AWS (VMC)**, where the default guest-ops path can't reach the ESXi host; leave both unset elsewhere. See [docs/operations.md → Post-publish smoke test](docs/operations.md#post-publish-smoke-test). |

For `BUILD_PASSWORD_ENCRYPTED` you need a SHA-512 hash. Generate it on the runner VM (or any Linux shell — Codespace, WSL, an existing server):

```bash
openssl passwd -6 'YourBuildPassword'
```

Paste the `$6$…` output into the secret value field.

### 5. Add repository variables (optional)

**Settings → Secrets and variables → Actions → Variables tab:**

| Variable | Default | Purpose |
|---|---|---|
| `VSPHERE_INSECURE` | `false` | `true` to skip vCenter TLS verification. A variable, not a secret: as a secret, GitHub masks every `true` in the logs |
| `CONTENT_LIBRARY` | `Packer-ISOs` | Content Library name |
| `RUNNER_LABEL` | `self-hosted` | Override if you registered the runner with a custom label |
| `TEMPLATE_RETENTION_COUNT` | `2` | Templates kept per `(version, role)` after prune |
| `TEMPLATE_PRUNE_DRY_RUN` | `false` | Set `true` to preview destroy plans before the first real prune |
| `TEMPLATE_CONTENT_LIBRARY` | the ISO library | Publish finished templates to a different Content Library than the ISOs |
| `QUARANTINE_RETAIN_DAYS` | `30` | `rotate-templates` deletes quarantined templates older than this (`0` = never) |
| `PREFLIGHT_MIN_FREE_GB` | `60` | Free space the pre-flight check requires on `VSPHERE_DATASTORE` |

### 6. Seed the Content Library with ISOs

**Actions → Upload ISOs to Content Library → Run workflow.** Default `ubuntu_versions` is `2204 2404 2604`. Takes roughly 10–20 minutes per ISO depending on bandwidth. The workflow creates the Content Library if it doesn't exist, downloads each ISO with SHA256 verification, and imports it.

### 7. Trigger your first build

**Actions → Build Packer Templates → Run workflow.** Pick `2404-server` (or any single target) for a quick first smoke. Expect roughly 25 minutes wall-clock for a server build, plus another 5 for the post-publish smoke test.

After this initial setup the pipeline runs itself:

| When | What |
|---|---|
| Sundays 02:00 UTC | Rebuild every template, picking up the latest security patches |
| Mondays 06:00 UTC | Check Ubuntu for new ISO point releases; open a bump PR + dispatch the upload if drift is found |
| Mondays 06:30 UTC | Check the Packer plugin pin and pre-commit hooks for newer releases (bump PR), and the runner's packer / govc (issue) |
| 1st of each month 03:00 UTC | Prune old templates per the retention policy |
| Every PR | `packer fmt` + `packer validate` + pre-commit hooks |
| Every successful build | Goss smoke test against a freshly-cloned template |

---

## ISO upload in detail

Triggered from **Actions → Upload ISOs to Content Library → Run workflow**. The workflow shells out to `scripts/upload-isos.sh` on the self-hosted runner, which downloads each ISO from `releases.ubuntu.com` with SHA256 verification and imports it via `govc`. Idempotent — already-present ISOs are skipped, so it's safe to re-run after a partial failure. Also dispatched automatically by `check-iso-updates.yml` when Ubuntu publishes a new point release.

**Workflow inputs (`workflow_dispatch`):**

| Input | Default | Description |
|---|---|---|
| `ubuntu_versions` | `2204 2404 2604` | Space-separated versions to process (blank for none) |
| `extra_isos` | `""` | Space-separated slugs from the [extras catalogue](#extras-catalogue-opt-in), or `all`. Blank skips extras entirely. |
| `content_library` | `""` | Content Library name to create or reuse. Blank uses the `CONTENT_LIBRARY` repo variable, else `Packer-ISOs` |
| `download_dir` | `/var/tmp/packer-isos` | Runner-side directory for ISO downloads |
| `keep_downloads` | `false` | `true` keeps the local copy after upload (useful when uploading to multiple vCenters) |
| `skip_checksum` | `false` | `true` skips SHA256 verification (not recommended) |

vCenter credentials and the Content Library backing datastore come from the GitHub Secrets you set during deploy (`VSPHERE_SERVER`, `VSPHERE_USER`, `VSPHERE_PASSWORD`, `VSPHERE_DATACENTER`, `VSPHERE_ISO_LIBRARY_DATASTORE`).

### ISO sources

| Version | ISO | Checksum |
|---|---|---|
| 22.04 LTS | [ubuntu-22.04.5-live-server-amd64.iso](https://releases.ubuntu.com/22.04/ubuntu-22.04.5-live-server-amd64.iso) | [SHA256SUMS](https://releases.ubuntu.com/22.04/SHA256SUMS) |
| 24.04 LTS | [ubuntu-24.04.5-live-server-amd64.iso](https://releases.ubuntu.com/24.04/ubuntu-24.04.5-live-server-amd64.iso) | [SHA256SUMS](https://releases.ubuntu.com/24.04/SHA256SUMS) |
| 26.04 LTS | [ubuntu-26.04.1-live-server-amd64.iso](https://releases.ubuntu.com/26.04/ubuntu-26.04.1-live-server-amd64.iso) | [SHA256SUMS](https://releases.ubuntu.com/26.04/SHA256SUMS) |

> **Point releases are auto-detected.** The [`check-iso-updates`](.github/workflows/check-iso-updates.yml) workflow runs every Monday and opens a PR rewriting these filenames across the repo when Ubuntu ships a new `.X` release (e.g. `26.04` → `26.04.1`). You shouldn't need to bump them by hand.

All builds use the **live-server ISO** for both server and desktop images. The desktop environment (`ubuntu-desktop-minimal`) is installed by the `desktop.sh` provisioner after the OS install completes — there is no separate desktop ISO to manage.

### Windows evaluation ISOs (opt-in)

Pick Windows ISOs the same way as Ubuntu: set the `windows_versions` workflow input (or `WINDOWS_VERSIONS` locally) to a space-separated list, or `all`. It's blank by default.

| Version | ISO |
|---|---|
| `2025` | Windows Server 2025 Evaluation |
| `2022` | Windows Server 2022 Evaluation |
| `2019` | Windows Server 2019 Evaluation |
| `11` | Windows 11 Enterprise Evaluation |

```text
windows_versions: 2025 2022
windows_versions: all
```

Each version is shorthand for its `windows-*-eval` slug in the extras catalogue below, so the two inputs can be mixed and a slug requested both ways is uploaded once. The links always serve Microsoft's latest Evaluation Center ISO, which comes with no checksum. An item already in the library is skipped, so delete it in vSphere to pull a newer refresh. Windows ISOs are 5–9 GB each.

### Extras catalogue (opt-in)

The uploader can also seed the same Content Library with non-Ubuntu homelab ISOs — useful when you want a single library that holds every distro you might clone a one-off VM from, not just the Packer build sources. Curated from Michael Cade's [iso_contentlib.sh](https://github.com/MichaelCade/2025-vSphere-Homelab/blob/main/iso_contentlib.sh).

Off by default. Opt in via the `extra_isos` workflow input (or `EXTRA_ISOS` env var locally). Pass a space-separated list of slugs, or `all` for every entry:

```text
extra_isos: debian-13 rocky-9 alpine-3.21
extra_isos: all
```

ISOs are processed **strictly serially** — each one is downloaded, checksum-verified (when the publisher offers a parseable SHA256SUMS/CHECKSUM), imported into the library, then deleted from the runner before the next one starts. Only ever one ISO on disk at a time, regardless of how many are requested.

A checksum **mismatch** aborts that ISO (the bad file is deleted and it is **not** imported); a failed download or import is likewise marked `FAILED` in the summary. Either way the batch continues — one broken slug doesn't stop the rest — but the run exits non-zero so a CI job still goes red.

Because the largest catalogue entries are full DVDs (~13 GB), the preflight disk check requires ~15 GB free in `download_dir` for a normal run (one ISO on disk at a time). With `keep_downloads: true` nothing is deleted between ISOs, so it instead requires roughly that much **per** ISO selected — `extra_isos: all` with `keep_downloads` wants several hundred GB.

| Family | Slugs |
|---|---|
| Debian | `debian-13`, `debian-11-arm64`, `debian-13-live-kde` |
| Enterprise Linux | `rocky-9`, `rocky-8`, `alma-9`, `alma-8`, `oracle-9`, `oracle-8` |
| Stream / Fedora | `centos-stream-10`, `centos-stream-9`, `fedora-41-server` |
| VMware Photon | `photon-5`, `photon-4` |
| Minimal / niche | `alpine-3.21`, `arch`, `artix-plasma-dinit`, `nixos-24.11-plasma`, `nixos-24.11-gnome`, `tinycore-15`, `solus-budgie` |
| Security | `kali-2026.1`, `parrot-7.2` |
| Ubuntu spins | `kubuntu-24.04`, `lubuntu-24.04`, `linuxmint-22.1` |
| Windows (eval) | `windows-server-2025-eval`, `windows-server-2022-eval`, `windows-server-2019-eval`, `windows-11-enterprise-eval` |

Checksum URLs are populated only for distros that publish a SHA256SUMS file the script can parse (Debian family, Alpine sidecar, Kali, Kubuntu/Lubuntu). Other entries download without verification and the script logs a clear warning — same trade-off Cade's script makes.

The Ubuntu point-release auto-detector (`check-iso-updates`) does **not** scan the extras catalogue — those slugs are pinned to specific releases and you bump them by editing the arrays in [`scripts/upload-isos.sh`](scripts/upload-isos.sh) when you want a newer build.

### Downloading an ISO locally

To fetch an ISO to your own machine without vCenter, for example to upload it by hand or keep a local copy, use `scripts/download.sh`. It is adapted from [`download.sh` in vmware/packer-examples-for-vsphere](https://github.com/vmware/packer-examples-for-vsphere/blob/develop/download.sh). It reads [`scripts/iso-catalog.json`](scripts/iso-catalog.json), which lists Ubuntu Server 22.04 / 24.04 / 26.04 and the Windows Server 2025 / 2022 / 2019 and Windows 11 Enterprise evaluations. It verifies checksums where the publisher has one, and saves ISOs under `iso/<os>/<dist>/<version>/<arch>/` (gitignored).

```bash
scripts/download.sh                      # menus
scripts/download.sh --os Linux --dist "Ubuntu Server" --version 24.04 --auto-continue
scripts/download.sh --os Windows --dist "Windows Server" --version 2025 --auto-continue
scripts/download.sh --deps               # check jq / curl / checksum tools
```

**On Windows**, the same script runs under Git Bash, MSYS2, Cygwin or WSL. Install jq with `winget install jqlang.jq`. If you don't have bash, use the native PowerShell version: it takes the same options in PowerShell form and needs no jq:

```powershell
pwsh scripts/download.ps1
pwsh scripts/download.ps1 -OS Windows -Dist "Windows Server" -Version 2025 -AutoContinue
```

The Microsoft Evaluation Center publishes no checksums, so the Windows ISOs download unverified with a warning. Put a SHA256 in the entry's `checksum` field to verify one. Both scripts exit 0 on success, 1 on a failed download or verification, and 2 on a usage error. A file already on disk that matches its checksum is not downloaded again.

---

## Variable reference

All variables are declared in `variables.pkr.hcl`. Connection details and credentials are supplied via GitHub Secrets at workflow runtime (see [docs/operations.md → GitHub Secrets](docs/operations.md#github-secrets) for the secret-to-variable mapping). Anything not covered by a secret — typically the hardware sizing defaults below — is overridden by editing the default in `variables.pkr.hcl` directly (via the GitHub web editor or a PR).

### vSphere connection

| Variable | Required | Default | Description |
|---|---|---|---|
| `vsphere_server` | yes | — | vCenter hostname or IP |
| `vsphere_user` | yes | — | vCenter username |
| `vsphere_password` | yes | — | vCenter password (sensitive) |
| `vsphere_insecure_connection` | no | `false` | Skip TLS verification |

### vSphere infrastructure

| Variable | Required | Default | Description |
|---|---|---|---|
| `vsphere_datacenter` | yes | — | Datacenter name |
| `vsphere_cluster` | no | `""` | Cluster name. Leave empty if targeting a host directly |
| `vsphere_host` | no | `""` | ESXi host. Required if `vsphere_cluster` is empty |
| `vsphere_datastore` | yes | — | Datastore for VM storage |
| `vsphere_network` | yes | — | Port group / network name for the VM NIC |
| `vsphere_folder` | no | `"packer"` | VM folder path for finished templates |
| `vsphere_iso_content_library` | no | `"Packer-ISOs"` | Content Library holding the install ISOs. Looked up by the data sources in `data.pkr.hcl` |
| `vsphere_template_content_library` | no | `"Packer-ISOs"` | Local Content Library to publish finished templates into as updatable OVF items — defaults to the ISO library. `""` = disable. See [Publishing templates to a Content Library](#publishing-templates-to-a-content-library) |

### Build credentials

| Variable | Required | Default | Description |
|---|---|---|---|
| `build_username` | no | `"ubuntu"` | Admin user created during install |
| `build_password` | yes | — | Plaintext password for SSH during build (sensitive) |
| `build_password_encrypted` | yes | — | SHA-512 hash for autoinstall user-data. Generate: `openssl passwd -6 '<password>'` |

### VM hardware — server

| Variable | Default | Description |
|---|---|---|
| `server_cpu_count` | `2` | vCPU cores |
| `server_ram_mb` | `4096` | RAM in MB (all server variants) |
| `server_disk_gb` | `40` | OS disk size in GB |

### VM hardware — desktop

| Variable | Default | Description |
|---|---|---|
| `desktop_cpu_count` | `4` | vCPU cores |
| `desktop_ram_mb` | `8192` | RAM in MB |
| `desktop_disk_gb` | `60` | OS disk size in GB |

### VM hardware — general

| Variable | Default | Description |
|---|---|---|
| `vm_hardware_version` | `21` | VMware hardware version. 19 = vSphere 7.0 U2, 20 = vSphere 8.0, 21 = vSphere 8.0 U2 |

### OS configuration

Threaded into the autoinstall user-data at render time, so they apply to every clone of the produced template. Defaults match Ubuntu's own installer defaults; override per-build by editing [`variables.pkr.hcl`](variables.pkr.hcl).

| Variable | Default | Description |
|---|---|---|
| `locale` | `en_GB.UTF-8` | System locale (LANG / LC_*). Examples: `en_US.UTF-8`, `de_DE.UTF-8`, `fr_FR.UTF-8`. Must be a locale Ubuntu's autoinstall accepts — check `locale -a` on any Ubuntu host for valid values. |
| `keyboard_layout` | `gb` | Keyboard layout code mapped to subiquity's `keyboard.layout`. Examples: `us`, `de`, `fr`, `es`. See `localectl list-keymaps` for valid values. |
| `timezone` | `Europe/London` | IANA timezone name, e.g. `America/New_York`, `Asia/Tokyo`. Sets `/etc/localtime` and `/etc/timezone` in the installed OS. |

### ISO paths

There are no ISO path variables. `data.pkr.hcl` declares one
`vsphere-content-library-item` data source per Ubuntu release, which finds the
ISO in `vsphere_iso_content_library` by item-name glob
(`ubuntu-26.04*-live-server-amd64`) and takes the most recently modified match
(`latest = true`). The data source returns a `<library>/<item>/<file>` path,
which `iso_paths` accepts directly — the builder resolves the library's backing
datastore itself.

Practically: a new Ubuntu point release is picked up as soon as
`upload-isos.yml` imports it into the library, with no variable to bump and no
commit. The glob is what absorbs `26.04` → `26.04.1` → `26.04.2` drift.

**Content Library required.** ISOs on a plain datastore are no longer
supported — the previous `vsphere_iso_datastore` + `ubuntu_*_iso_path`
bracket-path mechanism has been removed. Requires vsphere plugin 2.3.0+.

---

## VM specifications

### Server images

| Setting | Value |
|---|---|
| OS | Ubuntu Server (minimal) |
| vCPUs | 2 (1 socket × 2 cores) |
| RAM | 4 GB (all server variants) |
| Disk | 40 GB thin-provisioned (LVM) |
| Network | vmxnet3, DHCP |
| Firmware | EFI (Secure Boot disabled — needed so Packer can inject autoinstall args via the GRUB command line) |
| Extra packages | open-vm-tools, curl, wget, vim, git, net-tools (installed by `setup.sh` / `vmtools.sh`, not autoinstall) |

### Desktop images

| Setting | Value |
|---|---|
| OS | Ubuntu Desktop (ubuntu-desktop-minimal + GNOME) |
| vCPUs | 4 (1 socket × 4 cores) |
| RAM | 8 GB |
| Disk | 60 GB thin-provisioned (LVM) |
| Network | vmxnet3, DHCP |
| Firmware | EFI (Secure Boot disabled) |
| Extra packages | open-vm-tools, open-vm-tools-desktop, ubuntu-desktop-minimal, curl, wget, vim, git (installed by `setup.sh` / `desktop.sh` / `vmtools.sh`, not autoinstall) |

### Xubuntu desktop image (24.04 only)

`ubuntu-2404-xubuntu` has the same hardware and install as the desktop image, but with Xfce on LightDM in place of GNOME on GDM3 (`xubuntu-desktop-minimal`, `lightdm`, `network-manager`; no `gdm3`). Xfce 4.18 is X11 only, so it suits tools that capture the screen or send input through X11 and don't support Wayland, such as NVIDIA NOCA's computer-use controllers. Build it with the `2404-xubuntu` target; `all`, `all-linux` and `all-desktops` include it.

All sizes are configurable via variables.

---

## What gets installed

### OS install (autoinstall / cloud-init)

The autoinstall seed is written to a small ISO (labelled `cidata`) at build time via Packer's `cd_content` mechanism. No HTTP server is required — vSphere mounts the seed disc directly. The installer runs fully unattended and powers off the VM when complete.

Key autoinstall steps:
- `source.id: ubuntu-server-minimal` — selects curtin's `fsimage` install source (single-layer mount + tar/cp copy) rather than the default `fsimage-layered` (mount + overlay + copy). On Ubuntu 26.04 the layered handler trips a kernel oops in `ovl_iterate_merged` during the curtin cmd-extract stage ([LP #2150586](https://bugs.launchpad.net/subiquity/+bug/2150586) and friends). The minimal source avoids the overlay code path entirely. 22.04 / 24.04 don't hit the bug but use the same source for consistency.
- `packages: [open-vm-tools]` — installed by subiquity from the network repo into the target rootfs at the in-target apt stage. The minimal squashfs doesn't include open-vm-tools by default, so without this the cloned VM would never report an IP to vSphere.
- LVM storage layout on the first available disk
- SSH server enabled (`allow-pw: true`) so Packer can connect
- Passwordless sudo granted to the build user for provisioner scripts
- `datasource_list: [None]` written to `/etc/cloud/cloud.cfg.d/99-packer.cfg` — neutralises cloud-init on cloned VMs without disabling its systemd units (the older `cloud-init.disabled` approach broke 24.04 networking because cloud-init's boot units are in the dependency chain)
- UFW disabled and the unit masked to `/dev/null` so the firewall does not block SSH on first boot of clones

`snaps: []` is explicitly empty — every snap that needs `systemctl` or D-Bus during install would deadlock inside subiquity's headless chroot on 26.04, so any post-install snap work happens via shell provisioners below.

### Shell provisioners (`scripts/`)

**`setup.sh`** — runs after the OS install completes (every variant):
- `apt-get update && apt-get upgrade` (full security upgrade)
- Installs common utilities (curl, wget, vim, git, net-tools, etc.)
- Disables swap and tunes `vm.swappiness`
- Removes SSH host keys, then installs a oneshot `ssh-host-keygen.service` systemd unit that regenerates them before `ssh.socket` / `ssh.service` on the first boot of each clone (needed because socket-activated SSH on 22.04+ never triggers `ssh-keygen@.service`)
- Installs a oneshot `firstboot-hostname.service` that appends a 6-hex-char suffix derived from the vSphere VM UUID to the hostname (e.g. `ubuntu-2604-server-3a4f5b`) on the first boot of each clone — stable across reboots of the same VM, unique across clones. Avoids DNS / monitoring / Slack collisions when multiple clones boot on the same network. Runs before `network-pre.target` so DHCP announces the unique name; disables itself after the first successful run via a sentinel at `/var/lib/packer-firstboot/hostname.done`.
- Appends SSH hardening config (`PermitRootLogin no`, etc.)
- Truncates `/etc/machine-id` so each clone gets a fresh ID + DHCP lease
- Optionally creates a persistent admin user and imports SSH keys via `ssh-import-id-gh`
- Zeroes free disk space for smaller template storage footprint

**`desktop.sh`** — runs only for the desktop variants, after `setup.sh`:
- Installs `ubuntu-desktop-minimal` and `open-vm-tools-desktop`. With `DESKTOP_FLAVOUR=xubuntu` (the `ubuntu-2404-xubuntu` source) it installs `xubuntu-desktop-minimal`, `lightdm` and `network-manager` instead of `ubuntu-desktop-minimal`, makes LightDM the display manager and boots to `graphical.target`
- Holds snap auto-refresh for 60 days so it does not race with the remaining provisioners
- Rewrites `/etc/netplan/{50-cloud-init,00-installer-config}.yaml` to use `renderer: NetworkManager` + `match: name: "en*"`. Without this, netplan + NM bake the install-time MAC into the rendered NM keyfile, and cloned VMs with a fresh MAC find no matching profile (device stays "unmanaged", no DHCP, no SSH). Matching by interface name pattern is hardware-version-stable on VMware so the keyfile survives the MAC regeneration on clone.

**`vmtools.sh`** — runs last (every variant):
- Verifies `open-vm-tools` is running (the package itself is installed by autoinstall's `packages: [open-vm-tools]` directive)
- Installs `open-vm-tools-desktop` if a display manager is detected
- Enables and starts the service
- Reports the running version

---

## Customisation

### Adding Ansible provisioning

Replace or supplement the shell provisioners in any build block:

```hcl
provisioner "ansible" {
  playbook_file   = "${path.root}/ansible/site.yml"
  user            = var.build_username
  use_proxy       = false
  ansible_env_vars = [
    "ANSIBLE_HOST_KEY_CHECKING=False"
  ]
}
```

Requires the `ansible` Packer plugin — add to `packer.pkr.hcl`:

```hcl
ansible = {
  version = ">= 1.1.0"
  source  = "github.com/hashicorp/ansible"
}
```

### Static IP instead of DHCP

Edit the `network:` section in `templates/server-user-data.pkrtpl` and/or `templates/desktop-user-data.pkrtpl`. One file serves all three releases, and it uses the doubly-nested `network: { network: { version: 2, … } }` form that subiquity accepts on 22.04, 24.04 and 26.04. Keep that nesting, and replace the DHCP interface with a static one:

```yaml
  network:
    network:
      version: 2
      ethernets:
        mainif:
          match:
            driver: vmxnet3
          dhcp4: false
          addresses: [192.168.1.50/24]
          routes:
            - to: default
              via: 192.168.1.1
          nameservers:
            addresses: [1.1.1.1, 8.8.8.8]
```

`routes` replaces the deprecated `gateway4`. A static address is baked into every clone of the template, so this only suits a one-off build. For normal use keep DHCP and set addresses on the clones. Note that the build still needs to reach the VM over SSH, so the address must be routable from the runner.

### Different storage layout

Replace the `storage` block in the user-data template. For example, to use a direct (non-LVM) layout:

```yaml
storage:
  layout:
    name: direct
```

Or to add a separate `/data` partition, use the full `storage` config syntax documented at [ubuntu.com/server/docs/install/autoinstall-reference](https://ubuntu.com/server/docs/install/autoinstall-reference).

### Adjusting VM hardware

Edit the defaults in [`variables.pkr.hcl`](variables.pkr.hcl) directly — via the GitHub web editor (pencil icon → commit) or a PR. The `build-templates` workflow uses these defaults as-is; there is no separate hardware overrides file.

```hcl
variable "server_cpu_count" {
  default = 4
}
variable "server_ram_mb" {
  default = 4096
}
variable "server_disk_gb" {
  default = 80
}
```

### Publishing templates to a Content Library

Each source publishes its finished template into a Content Library as an **updatable OVF item**, in addition to the inventory VM template. This is **on by default** and targets the **same library the ISOs live in** (`Packer-ISOs`), so a single library holds both the source ISOs and the built templates.

- **Variable:** `vsphere_template_content_library` (default `Packer-ISOs`). Set it to a different library name to publish elsewhere, or to `""` to disable.
- **CI:** defaults to the `CONTENT_LIBRARY` repo variable (the ISO library, `Packer-ISOs` if unset). Set the optional repo **variable** `TEMPLATE_CONTENT_LIBRARY` to publish templates to a different library than the ISOs.

```hcl
# Default: templates land in the same library as the ISOs (Packer-ISOs).
# Override to a separate library:
vsphere_template_content_library = "Packer-Templates"
# Or disable publishing entirely (inventory VM template still produced):
vsphere_template_content_library = ""
```

The library must already exist and be a **Local**-type library. Each source publishes under a **stable** name (`ubuntu-2404-server`, `ubuntu-2404-desktop`, …) with **no build date**, so repeat/weekly builds **update the same OVF item in place** — the library always holds the latest. The dated inventory VM template (`convert_to_template = true`, still produced) is the thing `rotate-templates`/`prune-templates` manage; the library item is the portable, multi-vCenter-distributable copy.

**In CI, the live item only changes after the smoke test passes.** CI sets `vsphere_template_library_item_suffix = "-candidate"`, so Packer publishes to `ubuntu-2404-server-candidate` and leaves `ubuntu-2404-server` alone. If the clone smoke test passes, the smoke job runs [`scripts/promote-library-item.sh`](scripts/promote-library-item.sh). It renames the live item to `ubuntu-2404-server-previous` (a one-deep rollback copy), then renames the candidate to `ubuntu-2404-server`. If smoke fails, the live item keeps serving the last tested build and the candidate stays in the library for inspection. The next build removes stale candidates before it starts. Local builds leave the suffix empty and publish straight to the live name, as before. The inventory template works the same way: CI builds `candidate-ubuntu-2404-server-<date>` and renames it to `ubuntu-2404-server-<date>` only after smoke passes, so anything that clones the newest `ubuntu-2404-server-*` template never gets an untested build. See [docs/operations.md → Candidate templates](docs/operations.md#candidate-templates).

To roll back to the previous build by hand:

```bash
govc library.update -n ubuntu-2404-server-bad /Packer-ISOs/ubuntu-2404-server
govc library.update -n ubuntu-2404-server     /Packer-ISOs/ubuntu-2404-server-previous
```

> OVF items are used (`ovf = true`) precisely because VM-template library items **cannot** be updated — a same-name re-import would fail. The build VM is **not** destroyed (`destroy` is left at its default) since it still becomes the inventory template.

Because publishing is now on by default, the build user needs **Add / Update / Delete library item** on the target library (Delete is for the CI promote and stale-candidate cleanup) (`Packer-ISOs` by default) — see [docs/operations.md → vSphere privileges](docs/operations.md#vsphere).

---

## Operations

The full operator reference — self-hosted runner setup, per-workflow detail, required vSphere + GitHub Actions permissions, build lifecycle (smoke + retention), and troubleshooting — lives in **[docs/operations.md](docs/operations.md)**.

Key anchors:

- [Setting up the runner](docs/operations.md#setting-up-the-runner) — pre-install commands for zero-sudo operation
- [Required vSphere privileges](docs/operations.md#vsphere) and [GitHub Actions permissions](docs/operations.md#github-actions)
- [GitHub Secrets reference](docs/operations.md#github-secrets) — every secret + which workflow uses it
- [Workflow: build-templates](docs/operations.md#workflow-build-templates) and [Post-publish smoke test](docs/operations.md#post-publish-smoke-test)
- [Template lifecycle](docs/operations.md#template-lifecycle) — retention policy + the standalone rotation workflow
- [Troubleshooting](docs/operations.md#troubleshooting)

---

## Security notes

- Credentials live in GitHub Secrets, never in the repo. `.gitignore` covers `*.pkrvars.hcl` as a belt-and-braces guard in case anyone ever creates a local vars file for ad-hoc testing.
- The build user gets passwordless sudo and SSH password auth during the build (needed for Packer's provisioners). `scripts/finalize.sh` runs as the last provisioner and removes both — `/etc/sudoers.d/90-packer-${build_username}` and `/etc/ssh/sshd_config.d/10-packer-pwauth.conf` — before Packer converts the VM to a template. Clones therefore require pubkey SSH and password-prompted sudo, matching Ubuntu 22.04+ defaults. The goss specs assert both files are absent post-finalize so a regression here would fail the build.
- SSH host keys are wiped by `setup.sh` and regenerated on the first boot of each cloned VM by a oneshot systemd unit (`ssh-host-keygen.service`) that runs before `ssh.socket` and `ssh.service`, then disables itself. This works around the fact that 22.04+ socket-activated SSH never triggers the stock `ssh-keygen@.service`.
- Cloud-init is neutralised on cloned VMs via `/etc/cloud/cloud.cfg.d/99-packer.cfg` containing `datasource_list: [None]` (a no-op datasource). Cloud-init's systemd units still run but do nothing — they are intentionally **not** disabled because cloud-init's boot units are in the dependency chain on 24.04 and disabling them breaks networking. To re-enable cloud-init in your deployment workflow, remove that file.
