# =============================================================================
# validate.ps1: checks for Windows templates (the Windows counterpart of goss)
# =============================================================================
#   -Mode Build   run by Packer inside the build VM, before sysprep
#   -Mode Clone   run by scripts/smoke-test-windows.sh inside a clone of the
#                 finished template, after its first boot
#
# Every check runs; a summary follows, and the exit code is 1 if any failed,
# so the build (or smoke test) fails and the template is not published.
# =============================================================================
param(
    [ValidateSet('Build', 'Clone')][string]$Mode = 'Build',
    [string]$ExpectedTimezone = ''
)

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'
$script:failures = 0

# The smoke test passes the time zone in the environment: guest operations
# join arguments into one command line, which mangles a quoted value with spaces.
if (-not $ExpectedTimezone -and $env:EXPECTED_TIMEZONE) { $ExpectedTimezone = $env:EXPECTED_TIMEZONE }

function Check([string]$Name, [scriptblock]$Test) {
    $ok = $false
    $detail = ''
    try {
        $result = & $Test
        if ($result -is [array]) { $ok = [bool]$result[0]; $detail = "$($result[1])" } else { $ok = [bool]$result }
    } catch {
        $detail = $_.Exception.Message
    }
    if ($ok) { Write-Output "[PASS] $Name $detail" }
    else { Write-Output "[FAIL] $Name $detail"; $script:failures++ }
}

function WinRMValue([string]$Path) {
    (Get-Item -LiteralPath "WSMan:\localhost\$Path").Value
}

Write-Output "==> validate.ps1 -Mode $Mode on $env:COMPUTERNAME"

# -- Both modes ----------------------------------------------------------------
Check 'VMware Tools service running and automatic' {
    $s = Get-Service -Name VMTools -ErrorAction Stop
    @(($s.Status -eq 'Running' -and $s.StartType -eq 'Automatic'), "($($s.Status), $($s.StartType))")
}
Check 'vmxnet3 adapter up' {
    $nic = Get-NetAdapter | Where-Object { $_.InterfaceDescription -match 'vmxnet3' }
    @(($nic -and ($nic.Status -contains 'Up')), "($(@($nic).Count) adapter(s): $(@($nic.Status) -join ', '))")
}
Check 'Has an IPv4 address' {
    $ip = Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notmatch '^(127\.|169\.254\.)' }
    @([bool]$ip, "($(@($ip.IPAddress) -join ', '))")
}
Check 'PVSCSI storage controller in use' {
    $c = Get-CimInstance Win32_SCSIController | Where-Object { $_.Name -match 'PVSCSI' }
    @([bool]$c, "($(@($c.Name) -join ', '))")
}
Check 'Hibernation off' { -not (Test-Path -LiteralPath "$env:SystemDrive\hiberfil.sys" -ErrorAction SilentlyContinue) }
Check 'Remote Desktop enabled with NLA' {
    $ts  = Get-ItemProperty 'HKLM:\System\CurrentControlSet\Control\Terminal Server'
    $rdp = Get-ItemProperty 'HKLM:\System\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp'
    ($ts.fDenyTSConnections -eq 0 -and $rdp.UserAuthentication -eq 1)
}
Check 'WinRM service running' { (Get-Service WinRM).Status -eq 'Running' }
Check 'Telemetry service disabled' {
    $s = Get-Service DiagTrack -ErrorAction SilentlyContinue
    (-not $s) -or ($s.StartType -eq 'Disabled')
}
if ($ExpectedTimezone) {
    Check "Time zone is $ExpectedTimezone" {
        $tz = (Get-TimeZone).Id
        @(($tz -eq $ExpectedTimezone), "(is $tz)")
    }
}
Check 'Windows is a Server edition' {
    $os = Get-CimInstance Win32_OperatingSystem
    @(($os.ProductType -ne 1), "($($os.Caption))")
}

# -- Clone only: what sysprep and the first-boot script should have done ------
if ($Mode -eq 'Clone') {
    Check 'First-boot hardening ran' { Test-Path -LiteralPath 'C:\ProgramData\Packer\firstboot.done' }
    Check 'Hostname generalized (not the build name)' {
        @(($env:COMPUTERNAME -notmatch '^PACKER-'), "($env:COMPUTERNAME)")
    }
    Check 'WinRM basic auth off' { (WinRMValue 'Service\Auth\Basic') -eq 'false' }
    Check 'WinRM unencrypted traffic off' { (WinRMValue 'Service\AllowUnencrypted') -eq 'false' }
    Check 'Build-only WinRM firewall rule removed' { -not (Get-NetFirewallRule -Name 'WinRM-HTTP-In-Packer' -ErrorAction SilentlyContinue) }
    Check 'No unattend files left with the admin password' {
        $left = @('C:\Windows\Panther\unattend.xml', 'C:\Windows\Panther\Unattend\unattend.xml',
                  'C:\Windows\System32\Sysprep\unattend.xml', 'C:\Windows\Temp\sysprep-unattend.xml') |
            Where-Object { Test-Path -LiteralPath $_ }
        @((-not $left), "($($left -join ', '))")
    }
    Check 'Licence not expired' {
        $lic = Get-CimInstance SoftwareLicensingProduct -Filter "PartialProductKey IS NOT NULL AND ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f'" |
            Select-Object -First 1
        # 1 = Licensed, 2 = OOB grace, 3 = OOT grace, 4 = non-genuine grace,
        # 5 = notification (expired), 6 = extended grace.
        @(($lic -and $lic.LicenseStatus -in 1, 2, 3, 4, 6), "(status $($lic.LicenseStatus), $([int]($lic.GracePeriodRemaining / 1440)) day(s) left)")
    }
}

# -- Build only ----------------------------------------------------------------
if ($Mode -eq 'Build') {
    Check 'No reboot pending' {
        -not ((Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
              (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'))
    }
}

Write-Output ''
if ($script:failures -gt 0) {
    Write-Output "==> $($script:failures) check(s) failed"
    exit 1
}
Write-Output '==> All checks passed'
exit 0
