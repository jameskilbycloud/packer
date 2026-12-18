# =============================================================================
# cleanup.ps1: final cleanup and first-boot script, before sysprep
# =============================================================================
# Runs as an ordinary provisioner after validate.ps1, so its few minutes of
# DISM work happen while Packer is still watching, and a failure shows up as a
# provisioner error. It:
#   1. cleans up (temp files, update cache, component store, event logs)
#   2. installs C:\Windows\Setup\Scripts\SetupComplete.cmd, which runs on each
#      clone's first boot to undo the build-only WinRM settings and delete the
#      unattend files that hold the Administrator password
# sysprep.ps1 (the shutdown_command) then only has to start sysprep.
#
# This used to be the first half of sysprep.ps1. Running it inside the
# shutdown_command kept that WinRM call open for ~6 minutes, until sysprep
# /generalize took the network down under it, and Packer failed the build
# with "error sending shutdown command ... no route to host".
# =============================================================================

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'

Write-Output '==> Cleaning the component store (can take a few minutes)'
& { $ErrorActionPreference = 'Continue'; Dism.exe /Online /Cleanup-Image /StartComponentCleanup /Quiet 2>&1 | Out-Null }

Write-Output '==> Clearing the Windows Update download cache'
Stop-Service -Name wuauserv -Force -ErrorAction SilentlyContinue
Remove-Item -Path 'C:\Windows\SoftwareDistribution\Download\*' -Recurse -Force -ErrorAction SilentlyContinue

# Runs before sysprep.ps1 and sysprep-unattend.xml are uploaded, so nothing
# in C:\Windows\Temp needs to be kept. Packer's own copy of this script lives
# there too; PowerShell has already read it, so deleting it is harmless.
Write-Output '==> Removing temp files and the install-time unattend file'
Remove-Item -Path 'C:\Windows\Temp\*' -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -Path "$env:TEMP\*" -Recurse -Force -ErrorAction SilentlyContinue
# Setup caches the install's Autounattend.xml (with the password) here.
Remove-Item -Path 'C:\Windows\Panther\unattend.xml', 'C:\Windows\Panther\Unattend\unattend.xml' -Force -ErrorAction SilentlyContinue

Write-Output '==> Installing the first-boot script for clones'
New-Item -ItemType Directory -Force -Path 'C:\Windows\Setup\Scripts' | Out-Null
Set-Content -Path 'C:\Windows\Setup\Scripts\SetupComplete.cmd' -Encoding Ascii -Value @'
@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Windows\Setup\Scripts\firstboot.ps1 > C:\Windows\Setup\Scripts\firstboot.log 2>&1
'@
Set-Content -Path 'C:\Windows\Setup\Scripts\firstboot.ps1' -Encoding UTF8 -Value @'
# Runs once as SYSTEM on each clone's first boot (SetupComplete.cmd), after
# Windows Setup finishes and before anyone can log on.
$ErrorActionPreference = 'Continue'
# Undo the build-only WinRM settings from bootstrap.ps1. WinRM itself stays
# on with the Windows Server defaults (Kerberos / Negotiate).
winrm set winrm/config/service '@{AllowUnencrypted="false"}'
winrm set winrm/config/service/auth '@{Basic="false"}'
Remove-NetFirewallRule -Name 'WinRM-HTTP-In-Packer' -ErrorAction SilentlyContinue
# The one-off task sysprep.ps1 used to start sysprep outside WinRM.
Unregister-ScheduledTask -TaskName 'PackerSysprep' -Confirm:$false -ErrorAction SilentlyContinue
# Setup copies the sysprep unattend file, with the Administrator password,
# to these places.
Remove-Item -Force -ErrorAction SilentlyContinue -Path @(
    'C:\Windows\Panther\unattend.xml',
    'C:\Windows\Panther\Unattend\unattend.xml',
    'C:\Windows\System32\Sysprep\unattend.xml',
    'C:\Windows\Temp\sysprep-unattend.xml',
    'C:\Windows\Temp\packer-sysprep.ps1')
New-Item -ItemType Directory -Force -Path 'C:\ProgramData\Packer' | Out-Null
Set-Content -Path 'C:\ProgramData\Packer\firstboot.done' -Value (Get-Date -Format o)
'@

Write-Output '==> Clearing event logs'
& {
    $ErrorActionPreference = 'Continue'
    wevtutil el | ForEach-Object { wevtutil cl "$_" 2>&1 | Out-Null }
}

Write-Output '==> cleanup.ps1 complete'
