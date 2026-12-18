# =============================================================================
# Windows Server templates: Windows Server 2025 Standard (Desktop Experience)
# =============================================================================
# Run locally:
#   packer build -var-file=variables.pkrvars.hcl \
#     -only='windows-server-2025.vsphere-iso.windows-server-2025-standard' .
#
# ── Design notes ─────────────────────────────────────────────────────────────
#
# ISO — read straight from the Content Library item upload-isos.sh creates
# (WINDOWS_VERSIONS=2025), as a fixed <library>/<item>/<file> path. Not a
# vsphere-content-library-item data source like Ubuntu's: Packer evaluates
# every data source on every build, so a Windows lookup would fail all the
# Ubuntu builds whenever the Windows ISO isn't in the library.
#
# Drivers — PVSCSI disk and vmxnet3 NIC, as on the Ubuntu templates. Neither
# has a driver in Windows Setup, so the VMware Tools ISO is mounted as a
# second CD-ROM: the autounattend loads PVSCSI from it, and bootstrap.ps1
# installs Tools from it at first logon, which brings vmxnet3 (and with it,
# the network and the IP Packer is waiting for).
#
# Boot — Windows ISOs on EFI show "Press any key to boot from CD or DVD" for a
# few seconds. The boot command presses Space a few times to catch it. The
# presses that land after it reach the ISO's Windows Boot Manager menu
# ("Windows Setup [EMS Enabled]"), and any key there stops its countdown, so
# the VM would sit at the menu until ip_wait_timeout. The final Enter starts
# the highlighted Windows Setup entry; if the menu has already moved on, the
# Enter arrives while WinPE loads and is ignored.
#
# Sequence — Setup installs unattended (~10-15 min) → first automatic logon
# runs bootstrap.ps1 (Tools, then WinRM) → Packer connects over WinRM →
# configure.ps1 → restart (Tools asked for one) → validate.ps1 → cleanup.ps1
# → sysprep.ps1 as the shutdown command → template. Clones get a random
# hostname, keep the Administrator password, and tighten WinRM on first boot.
#
# The shutdown command only starts sysprep and returns. Sysprep /generalize
# takes the network down, so any WinRM call still open when it does is lost
# and Packer fails the build ("error sending shutdown command ... no route to
# host"). Slow cleanup therefore runs earlier, as cleanup.ps1.
#
# Validation — scripts/windows/validate.ps1 is the Windows counterpart of
# goss: -Mode Build here, -Mode Clone in the post-publish smoke test
# (scripts/smoke-test-windows.sh).
#
# Not yet: Windows Update during the build (the evaluation ISO is a recent
# refresh, but not fully patched), Server 2022 / 2019 / Windows 11.
# =============================================================================

locals {
  windows_admin_password = var.windows_admin_password != "" ? var.windows_admin_password : var.build_password
  # For the XML answer files: & < > in a password would otherwise break them.
  windows_admin_password_xml = replace(replace(replace(local.windows_admin_password, "&", "&amp;"), "<", "&lt;"), ">", "&gt;")

  windows_server_2025_iso_path = var.windows_server_2025_iso_path != "" ? var.windows_server_2025_iso_path : "${var.vsphere_iso_content_library}/windows-server-2025-eval/windows-server-2025-eval.iso"

  # Edition, from the install.wim index.
  windows_server_editions = {
    1 = "Standard (Server Core)"
    2 = "Standard (Desktop Experience)"
    3 = "Datacenter (Server Core)"
    4 = "Datacenter (Desktop Experience)"
  }

  windows_winrm_timeout = "60m"
}

source "vsphere-iso" "windows-server-2025-standard" {
  vcenter_server      = var.vsphere_server
  username            = var.vsphere_user
  password            = var.vsphere_password
  insecure_connection = var.vsphere_insecure_connection

  datacenter = var.vsphere_datacenter
  cluster    = var.vsphere_cluster != "" ? var.vsphere_cluster : null
  host       = var.vsphere_host != "" ? var.vsphere_host : null
  datastore  = var.vsphere_datastore
  folder     = var.vsphere_folder

  vm_name       = "windows-server-2025-standard-${local.build_date}"
  guest_os_type = var.windows_server_2025_guest_os_type
  notes         = "Windows Server 2025 ${local.windows_server_editions[var.windows_server_2025_image_index]} — built by Packer on ${local.build_timestamp} | git: ${var.git_commit}"
  vm_version    = var.vm_hardware_version

  CPUs            = var.windows_server_cpu_count
  cpu_cores       = 1
  RAM             = var.windows_server_ram_mb
  RAM_reserve_all = false

  firmware = "efi"

  disk_controller_type = ["pvscsi"]
  storage {
    disk_size             = var.windows_server_disk_gb * 1024
    disk_thin_provisioned = true
    disk_controller_index = 0
  }

  network_adapters {
    network      = var.vsphere_network
    network_card = "vmxnet3"
  }

  iso_paths = [
    local.windows_server_2025_iso_path,
    var.windows_vmtools_iso_path,
  ]

  cd_content = {
    "Autounattend.xml" = templatefile("${path.root}/templates/windows-server-autounattend.pkrtpl", {
      image_index    = var.windows_server_2025_image_index
      product_key    = var.windows_server_2025_product_key
      admin_password = local.windows_admin_password_xml
      computer_name  = "PACKER-WS2025"
      timezone       = var.windows_timezone
      input_locale   = var.windows_input_locale
    })
  }
  cd_files = ["${path.root}/scripts/windows/bootstrap.ps1"]
  cd_label = "WINBUILD"

  boot_order   = "disk,cdrom"
  boot_wait    = "2s"
  boot_command = ["<spacebar><wait1><spacebar><wait1><spacebar><wait1><spacebar><wait1><spacebar><wait3><enter>"]

  # No IP until bootstrap.ps1 installs Tools (after Setup, ~15-25 min).
  ip_wait_timeout   = "60m"
  ip_settle_timeout = "2m"

  communicator   = "winrm"
  winrm_username = "Administrator"
  winrm_password = local.windows_admin_password
  winrm_port     = 5985
  winrm_use_ssl  = false
  winrm_insecure = true
  winrm_timeout  = local.windows_winrm_timeout

  shutdown_command = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\\Windows\\Temp\\packer-sysprep.ps1"
  shutdown_timeout = "30m"

  convert_to_template = true

  dynamic "content_library_destination" {
    for_each = var.vsphere_template_content_library != "" ? [1] : []
    content {
      library     = var.vsphere_template_content_library
      name        = "windows-server-2025-standard${var.vsphere_template_library_item_suffix}"
      description = "Windows Server 2025 ${local.windows_server_editions[var.windows_server_2025_image_index]} — Packer ${local.build_timestamp} | git: ${var.git_commit}"
      ovf         = true
    }
  }
}

build {
  name    = "windows-server-2025"
  sources = ["source.vsphere-iso.windows-server-2025-standard"]

  provisioner "powershell" {
    scripts = ["${path.root}/scripts/windows/configure.ps1"]
  }

  # VMware Tools (installed by bootstrap.ps1) asked for a reboot.
  provisioner "windows-restart" {
    restart_timeout = "20m"
  }

  provisioner "file" {
    source      = "${path.root}/scripts/windows/validate.ps1"
    destination = "C:/Windows/Temp/packer-validate.ps1"
  }
  provisioner "powershell" {
    inline = ["& C:/Windows/Temp/packer-validate.ps1 -Mode Build -ExpectedTimezone '${var.windows_timezone}'; exit $LASTEXITCODE"]
  }

  # Cleanup and the clones' first-boot script. Empties C:\Windows\Temp, so it
  # must run before the sysprep files below are uploaded there.
  provisioner "powershell" {
    scripts = ["${path.root}/scripts/windows/cleanup.ps1"]
  }

  # Staged for the shutdown_command, which runs after every provisioner.
  provisioner "file" {
    source      = "${path.root}/scripts/windows/sysprep.ps1"
    destination = "C:/Windows/Temp/packer-sysprep.ps1"
  }
  provisioner "file" {
    content = templatefile("${path.root}/templates/windows-sysprep-unattend.pkrtpl", {
      admin_password = local.windows_admin_password_xml
      timezone       = var.windows_timezone
      input_locale   = var.windows_input_locale
    })
    destination = "C:/Windows/Temp/sysprep-unattend.xml"
  }

  post-processor "manifest" {
    output     = "${path.root}/manifests/windows-server-2025.json"
    strip_path = true
  }
}
