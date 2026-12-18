# =============================================================================
# configure.ps1: template configuration for Windows Server
# =============================================================================
# Runs through Packer's powershell provisioner once WinRM is up: the Windows
# counterpart of setup.sh. Cleanup that must happen last (temp files, event
# logs, component store) is in sysprep.ps1.
# =============================================================================

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'

Write-Output '==> Turning off hibernation (removes hiberfil.sys)'
powercfg /hibernate off

Write-Output '==> Setting the High performance power plan'
# GUID of the built-in High performance plan; some SKUs hide it. Native stderr
# would be a terminating error under 'Stop' in Windows PowerShell 5.1, so relax
# it for this one call.
& {
    $ErrorActionPreference = 'Continue'
    powercfg /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c 2>&1 | Out-Null
}
if ($LASTEXITCODE -ne 0) { Write-Output '    (High performance plan not available; leaving the default)' }

Write-Output '==> Enabling Remote Desktop with Network Level Authentication'
Set-ItemProperty -Path 'HKLM:\System\CurrentControlSet\Control\Terminal Server' -Name fDenyTSConnections -Value 0
Set-ItemProperty -Path 'HKLM:\System\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' -Name UserAuthentication -Value 1
Enable-NetFirewallRule -DisplayGroup 'Remote Desktop'

Write-Output '==> Disabling telemetry services'
foreach ($svc in 'DiagTrack', 'dmwappushservice') {
    $s = Get-Service -Name $svc -ErrorAction SilentlyContinue
    if ($s) {
        Write-Output "    $svc"
        Stop-Service -Name $svc -Force -ErrorAction SilentlyContinue
        Set-Service -Name $svc -StartupType Disabled
    }
}

Write-Output '==> Disabling telemetry scheduled tasks'
foreach ($task in @(
        '\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser',
        '\Microsoft\Windows\Application Experience\ProgramDataUpdater',
        '\Microsoft\Windows\Customer Experience Improvement Program\Consolidator',
        '\Microsoft\Windows\Customer Experience Improvement Program\UsbCeip')) {
    $path = (Split-Path $task -Parent) + '\'
    $name = Split-Path $task -Leaf
    Get-ScheduledTask -TaskPath $path -TaskName $name -ErrorAction SilentlyContinue | Disable-ScheduledTask | Out-Null
}

Write-Output '==> configure.ps1 complete'
