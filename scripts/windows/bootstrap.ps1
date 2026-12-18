# =============================================================================
# bootstrap.ps1: install VMware Tools, then enable WinRM for Packer
# =============================================================================
# Runs once, at the first (automatic) logon, from FirstLogonCommands in
# templates/windows-server-autounattend.pkrtpl. Output goes to
# C:\Windows\Temp\bootstrap.log.
#
# Order matters. Windows has no inbox vmxnet3 driver, so the VM has no network
# until VMware Tools is installed, and Packer finds the VM's IP through Tools.
# Installing Tools first means that by the time WinRM is listening, Packer can
# already see the IP and connect.
# =============================================================================

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'

function Log([string]$Message) { Write-Output "[$(Get-Date -Format o)] $Message" }

Log 'bootstrap.ps1 starting'

# -- VMware Tools --------------------------------------------------------------
# The Tools ISO is mounted as a CD-ROM. Older ISOs ship setup64.exe; Tools 13+
# ships only setup.exe. Check the file's version info so a setup.exe from some
# other disc (the Windows ISO has one) isn't picked by mistake.
$setup = $null
foreach ($drive in Get-PSDrive -PSProvider FileSystem) {
    foreach ($name in 'setup64.exe', 'setup.exe') {
        $candidate = Join-Path $drive.Root $name
        if (-not (Test-Path -LiteralPath $candidate)) { continue }
        $info = (Get-Item -LiteralPath $candidate).VersionInfo
        if ("$($info.ProductName) $($info.FileDescription)" -match 'VMware Tools') {
            $setup = $candidate
            break
        }
    }
    if ($setup) { break }
}
if (-not $setup) {
    Get-PSDrive -PSProvider FileSystem | Format-Table -AutoSize | Out-String | Write-Output
    throw 'VMware Tools installer not found on any drive. Check windows_vmtools_iso_path.'
}

Log "Installing VMware Tools from $setup"
# /v"..." passes the quoted string to msiexec and must have no space after /v.
# REBOOT=R suppresses the reboot; the windows-restart provisioner does it later.
# 3010 = success, reboot required.
$proc = Start-Process -FilePath $setup -ArgumentList '/S /v"/qn REBOOT=R ADDLOCAL=ALL"' -Wait -PassThru
if ($proc.ExitCode -notin 0, 3010) {
    throw "VMware Tools installer exited with code $($proc.ExitCode)"
}
Log "VMware Tools installed (exit code $($proc.ExitCode))"

# -- WinRM over HTTP, for the build only --------------------------------------
# Packer connects with basic auth over HTTP (5985). That is loosened here for
# the build and tightened again on every clone's first boot by the
# SetupComplete.cmd that sysprep.ps1 installs.
Log 'Enabling WinRM'
Enable-PSRemoting -Force -SkipNetworkProfileCheck
winrm quickconfig -q
winrm set winrm/config/service '@{AllowUnencrypted="true"}'
winrm set winrm/config/service/auth '@{Basic="true"}'
winrm set winrm/config '@{MaxTimeoutms="1800000"}'
winrm set winrm/config/winrs '@{MaxMemoryPerShellMB="2048"}'

# The NIC may come up on a Public network profile, where the default WinRM
# rule is closed. A build-only rule on every profile; removed on clones.
$ruleName = 'WinRM-HTTP-In-Packer'
if (-not (Get-NetFirewallRule -Name $ruleName -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -Name $ruleName -DisplayName 'WinRM HTTP (Packer build)' `
        -Protocol TCP -LocalPort 5985 -Action Allow -Direction Inbound -Profile Any | Out-Null
}

Set-Service -Name WinRM -StartupType Automatic
Restart-Service -Name WinRM

Log 'bootstrap.ps1 complete; WinRM listening on 5985'
