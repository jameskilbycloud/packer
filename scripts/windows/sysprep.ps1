# =============================================================================
# sysprep.ps1: final cleanup, then generalize and shut down
# =============================================================================
# Packer runs this as the shutdown_command, after every provisioner. It:
#   1. cleans up (temp files, update cache, component store, event logs)
#   2. installs C:\Windows\Setup\Scripts\SetupComplete.cmd, which runs on each
#      clone's first boot to undo the build-only WinRM settings and delete the
#      unattend files that hold the Administrator password
#   3. runs sysprep /generalize /oobe /shutdown with the unattend file the
#      file provisioner uploaded (templates/windows-sysprep-unattend.pkrtpl)
# Sysprep powers the VM off; Packer then converts it to a template.
# =============================================================================

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'
$unattend = 'C:\Windows\Temp\sysprep-unattend.xml'

if (-not (Test-Path -LiteralPath $unattend)) { throw "$unattend is missing" }

Write-Output '==> Cleaning the component store (can take a few minutes)'
& { $ErrorActionPreference = 'Continue'; Dism.exe /Online /Cleanup-Image /StartComponentCleanup /Quiet 2>&1 | Out-Null }

Write-Output '==> Clearing the Windows Update download cache'
Stop-Service -Name wuauserv -Force -ErrorAction SilentlyContinue
Remove-Item -Path 'C:\Windows\SoftwareDistribution\Download\*' -Recurse -Force -ErrorAction SilentlyContinue

Write-Output '==> Removing temp files and the install-time unattend file'
Get-ChildItem -Path 'C:\Windows\Temp' -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -ne $unattend } |
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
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
# Setup copies the sysprep unattend file, with the Administrator password,
# to these places.
Remove-Item -Force -ErrorAction SilentlyContinue -Path @(
    'C:\Windows\Panther\unattend.xml',
    'C:\Windows\Panther\Unattend\unattend.xml',
    'C:\Windows\System32\Sysprep\unattend.xml',
    'C:\Windows\Temp\sysprep-unattend.xml')
New-Item -ItemType Directory -Force -Path 'C:\ProgramData\Packer' | Out-Null
Set-Content -Path 'C:\ProgramData\Packer\firstboot.done' -Value (Get-Date -Format o)
'@

Write-Output '==> Clearing event logs'
& {
    $ErrorActionPreference = 'Continue'
    wevtutil el | ForEach-Object { wevtutil cl "$_" 2>&1 | Out-Null }
}

Write-Output '==> Running sysprep (generalize, OOBE, shut down)'
& "$env:windir\System32\Sysprep\sysprep.exe" /generalize /oobe /shutdown /quiet "/unattend:$unattend"
Write-Output '==> Sysprep started; the VM powers off when it finishes'
