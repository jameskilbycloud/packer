# =============================================================================
# sysprep.ps1: start sysprep /generalize /oobe /shutdown, then return
# =============================================================================
# Packer runs this as the shutdown_command, after every provisioner (cleanup
# is cleanup.ps1, an ordinary provisioner). It must return quickly: sysprep
# /generalize takes the network down, and if the WinRM call that started it
# is still open, Packer fails the build with "error sending shutdown command
# ... no route to host". Packer then waits up to shutdown_timeout for the VM
# to power off, and converts it to a template.
#
# Sysprep is started from a one-off scheduled task running as SYSTEM, not
# Start-Process: WinRM kills every process a session started when that
# session closes, which would take sysprep down with it. Each clone's
# firstboot.ps1 deletes the task.
# =============================================================================

$ErrorActionPreference = 'Stop'
$unattend = 'C:\Windows\Temp\sysprep-unattend.xml'

if (-not (Test-Path -LiteralPath $unattend)) { throw "$unattend is missing" }

$action = New-ScheduledTaskAction `
    -Execute "$env:windir\System32\Sysprep\sysprep.exe" `
    -Argument "/generalize /oobe /shutdown /quiet /unattend:$unattend"
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
Register-ScheduledTask -TaskName 'PackerSysprep' -Action $action -Principal $principal -Force | Out-Null
Start-ScheduledTask -TaskName 'PackerSysprep'

Write-Output '==> Sysprep started (generalize, OOBE, shut down); the VM powers off when it finishes'
exit 0
