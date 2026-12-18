#!/usr/bin/env pwsh
# Adapted from download.sh in vmware/packer-examples-for-vsphere (develop branch):
#   https://github.com/vmware/packer-examples-for-vsphere/blob/develop/download.sh
# (c) Broadcom. All Rights Reserved.
# The term "Broadcom" refers to Broadcom Inc. and/or its subsidiaries.
# SPDX-License-Identifier: BSD-2-Clause
<#
.SYNOPSIS
  Download a guest operating system ISO and verify its checksum: the Windows
  PowerShell equivalent of download.sh.

.DESCRIPTION
  For Windows hosts without Git Bash / WSL. Needs nothing beyond PowerShell
  (Windows PowerShell 5.1 or PowerShell 7+): the catalogue is read with
  ConvertFrom-Json and checksums are computed with Get-FileHash, so jq and the
  *sum commands are not required. Downloads use curl.exe (bundled with Windows
  10 1803 and later) when present, falling back to Invoke-WebRequest.

  Reads the same catalogue as download.sh, scripts/iso-catalog.json, and
  writes to the same layout: <iso_base_path>/<os>/<dist>/<version>/<arch>/.

  Each of -OS, -Dist, -Version and -Arch skips its menu; the others are shown
  as menus. With -AutoContinue nothing is prompted, an existing ISO that
  doesn't match its checksum is replaced, and the script exits 0 when the ISO
  is downloaded and verified (1 on failure, 2 on a usage error).

.EXAMPLE
  pwsh scripts/download.ps1
  pwsh scripts/download.ps1 -OS Linux -Dist "Ubuntu Server" -Version 24.04 -AutoContinue
  pwsh scripts/download.ps1 -OS Windows -Dist "Windows Server" -Version 2025 -AutoContinue
  pwsh scripts/download.ps1 -Deps
#>
[CmdletBinding()]
param(
  [Alias("j")][string]$Json = "",
  [string]$OS = "",
  [string]$Dist = "",
  [string]$Version = "",
  [string]$Arch = "",
  [switch]$AutoContinue,
  [Alias("d")][switch]$Deps
)

$ErrorActionPreference = "Stop"
# Invoke-WebRequest's progress bar slows multi-GB downloads to a crawl on 5.1.
$ProgressPreference = "SilentlyContinue"

# Resolves a path against a base directory unless it is already absolute.
function Resolve-FullPath([string]$Path, [string]$Base) {
  if (-not [System.IO.Path]::IsPathRooted($Path)) { $Path = Join-Path $Base $Path }
  return [System.IO.Path]::GetFullPath($Path)
}

if (-not $Json) { $Json = Join-Path $PSScriptRoot "iso-catalog.json" }
$Json = Resolve-FullPath $Json (Get-Location).Path

$script:LogFile = $null

function Write-Log([string]$Level, [string]$Message) {
  if (-not $script:LogFile) { return }
  $line = "{0} [{1}]: {2}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Level.ToUpper(), $Message
  Add-Content -LiteralPath $script:LogFile -Value $line
}

function Write-Info([string]$Message, [string]$Color = "Gray") {
  Write-Host $Message -ForegroundColor $Color
  Write-Log "info" $Message
}

function Write-Warn([string]$Message) {
  Write-Host $Message -ForegroundColor Yellow
  Write-Log "warn" $Message
}

function Write-Err([string]$Message) {
  Write-Host "Error: $Message" -ForegroundColor Red
  Write-Log "error" $Message
}

function Stop-Script([string]$Message, [int]$Code = 1) {
  Write-Err $Message
  exit $Code
}

function Show-Usage {
  Write-Host @"
Usage: download.ps1 [options]

Options:
  -Deps, -d            Check the required dependencies.
  -Json, -j            Specify the catalogue file.
                       Defaults to iso-catalog.json next to this script.
  -OS                  Specify the guest operating system (e.g., Linux, Windows).
  -Dist                Specify the distribution (e.g., Ubuntu Server, Windows Server).
  -Version             Specify the version (e.g., 24.04, 2025).
  -Arch                Specify the architecture (e.g., amd64, arm64).
  -AutoContinue        Download without prompts.
                       Requires -OS, -Dist, and -Version, and -Arch when a version
                       has more than one architecture.

Get-Help scripts/download.ps1 -Full for more.
"@
}

function Stop-Usage([string]$Message) {
  Write-Err $Message
  Write-Host ""
  Show-Usage
  exit 2
}

# The algorithms Get-FileHash supports, by the names the catalogue uses.
$HashAlgorithms = @{ sha1 = "SHA1"; sha256 = "SHA256"; sha384 = "SHA384"; sha512 = "SHA512"; md5 = "MD5" }

function Test-Dependencies {
  $ok = $true
  Write-Host ("[OK] PowerShell {0} is installed." -f $PSVersionTable.PSVersion) -ForegroundColor Green
  if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
    Write-Host "[OK] curl.exe is installed." -ForegroundColor Green
  } else {
    Write-Host "[OK] curl.exe is not installed; Invoke-WebRequest will be used." -ForegroundColor Green
  }
  if (Test-Path -LiteralPath $Json) {
    $catalog = Get-Content -LiteralPath $Json -Raw | ConvertFrom-Json
    $algorithms = @(Get-Algorithms $catalog)
    foreach ($a in $algorithms) {
      if ($HashAlgorithms.ContainsKey($a)) {
        Write-Host "[OK] ${a}: Get-FileHash supports it." -ForegroundColor Green
      } else {
        Write-Host "[X] ${a}: Get-FileHash does not support it." -ForegroundColor Red
        $ok = $false
      }
    }
  } else {
    Write-Host "[X] Catalogue not found: $Json" -ForegroundColor Red
    $ok = $false
  }
  return $ok
}

# Every checksum_algorithm in the catalogue, in lower case.
function Get-Algorithms($catalog) {
  $found = @{}
  foreach ($o in $catalog.os) {
    foreach ($d in (Get-Dists $o)) {
      foreach ($vp in $d.versions.PSObject.Properties) {
        foreach ($v in $vp.Value) {
          foreach ($a in $v.architectures) {
            if ($a.checksum_algorithm) { $found[$a.checksum_algorithm.ToLower()] = $true }
          }
        }
      }
    }
  }
  return $found.Keys | Sort-Object
}

# Linux entries list "distributions"; Windows entries list "types".
function Get-Dists($osEntry) {
  if ($osEntry.PSObject.Properties["distributions"]) { return @($osEntry.distributions) }
  if ($osEntry.PSObject.Properties["types"]) { return @($osEntry.types) }
  return @()
}

# Sorts version keys newest first: 26.04 > 24.04, 2025 > 2022. Keys that don't
# parse as numbers sort after the ones that do.
function Sort-Versions([string[]]$keys) {
  return $keys | Sort-Object -Descending -Property @{
    Expression = {
      $n = $_ -replace '^(\d+)$', '$1.0'
      $parsed = $null
      if ([version]::TryParse($n, [ref]$parsed)) { $parsed } else { [version]"0.0" }
    }
  }, @{ Expression = { $_ } }
}

if ($Deps) {
  $depsOk = Test-Dependencies
  Write-Host ""
  if (-not $AutoContinue) { Read-Host "Press Enter to continue" | Out-Null }
  if (-not $depsOk) { exit 1 }
}

if (-not (Test-Path -LiteralPath $Json)) { Stop-Script "Catalogue not found: $Json" }
try {
  $Catalog = Get-Content -LiteralPath $Json -Raw | ConvertFrom-Json
} catch {
  Stop-Script "Catalogue is not valid JSON: $Json"
}

function Get-Setting([string]$Name, $Default) {
  if ($Catalog.PSObject.Properties["settings"] -and $Catalog.settings.PSObject.Properties[$Name]) {
    $value = $Catalog.settings.$Name
    if ($null -ne $value -and "$value" -ne "") { return $value }
  }
  return $Default
}

# A relative ISO path is relative to this script, as in download.sh.
$IsoBasePath = Resolve-FullPath ([string](Get-Setting "iso_base_path" "../iso")) $PSScriptRoot
$RenameIso = "$(Get-Setting 'rename_iso' $false)" -eq "True"
$CleanupFailed = "$(Get-Setting 'cleanup_failed_iso_verification' $false)" -eq "True"

# A relative logging path is relative to the working directory, as in download.sh.
if ("$(Get-Setting 'download_logging_enabled' $false)" -eq "True") {
  $logDir = Resolve-FullPath ([string](Get-Setting "download_logging_path" ".")) (Get-Location).Path
  $logPath = Join-Path $logDir ([string](Get-Setting "download_logging_filename" "download.log"))
  try {
    New-Item -ItemType Directory -Force -Path $logDir | Out-Null
    if (-not (Test-Path -LiteralPath $logPath)) { New-Item -ItemType File -Path $logPath | Out-Null }
    $script:LogFile = $logPath
    Write-Log "info" "Log file: $logPath."
  } catch {
    Write-Warn "Warning: Logging is disabled. The log file cannot be written: $logPath"
  }
}

$ProjectName = if ($Catalog.project.name) { $Catalog.project.name } else { "ISO" }

function Show-Title {
  if (-not [Console]::IsOutputRedirected) { Clear-Host }
  $width = 80
  $sub = "D O W N L O A D"
  Write-Host ((" " * [Math]::Max(0, [int](($width - $ProjectName.Length) / 2))) + $ProjectName) -ForegroundColor Blue
  Write-Host ((" " * [int](($width - $sub.Length) / 2)) + $sub) -ForegroundColor Green
}

function Show-Info {
  if (-not [Console]::IsOutputRedirected) { Clear-Host }
  Write-Host $ProjectName -ForegroundColor Green
  Write-Host ""
  if ($Catalog.project.description) { Write-Host $Catalog.project.description; Write-Host "" }
  Write-Host "Adapted from download.sh in https://github.com/vmware/packer-examples-for-vsphere"
  Write-Host "(c) Broadcom. All Rights Reserved. BSD-2-Clause."
  Write-Host ""
  Show-Usage
  Read-Host "Press Enter to continue" | Out-Null
}

# Picks one of $Items. A preset value is checked and used; otherwise a menu is
# shown. Returns $null when the user goes back.
function Select-Item {
  param([string]$Noun, [string]$Option, [string]$Preset, [string[]]$Items,
        [string]$Heading, [string]$Prompt, [string]$Prefix = "", [ValidateSet("back", "info")][string]$Extra)

  if (-not $Items -or $Items.Count -eq 0) { Stop-Script "No $Noun options found in $Json." }

  if ($Preset) {
    if ($Items -ccontains $Preset) {
      Write-Host "Selected ${Noun}: $Preset" -ForegroundColor Green
      return $Preset
    }
    Write-Err "Unsupported ${Noun}: $Preset."
    Write-Host "Supported options are:" -ForegroundColor Blue
    foreach ($i in $Items) { Write-Host "- $i" -ForegroundColor Blue }
    exit 2
  }

  if ($AutoContinue) { Stop-Usage "-AutoContinue requires $Option." }

  $showMenu = $true
  while ($true) {
    if ($showMenu) {
      Show-Title
      Write-Host ""
      Write-Host "${Heading}:"
      Write-Host ""
      for ($n = 0; $n -lt $Items.Count; $n++) { Write-Host ("{0}: {1}{2}" -f ($n + 1), $Prefix, $Items[$n]) }
      Write-Host ""
      if ($Extra -eq "info") { Write-Host "Enter q to quit or i for info." } else { Write-Host "Enter b to go back, or q to quit." }
      Write-Host ""
      $showMenu = $false
    }
    $answer = Read-Host $Prompt
    if ($null -eq $answer) { Stop-Script "No input. Exiting." }
    $answer = $answer.Trim()
    if ($answer -match '^[qQ]$') { exit 0 }
    if ($answer -match '^[bB]$' -and $Extra -eq "back") { return $null }
    if ($answer -match '^[iI]$' -and $Extra -eq "info") { Show-Info; $showMenu = $true; continue }
    $num = 0
    if ([int]::TryParse($answer, [ref]$num) -and $num -ge 1 -and $num -le $Items.Count) {
      $choice = $Items[$num - 1]
      Write-Log "info" "Selected ${Noun}: $choice"
      return $choice
    }
    Write-Host ""
    Write-Warn "Invalid Selection: Enter a number between 1 and $($Items.Count)."
    Write-Host ""
  }
}

function Get-OsEntry([string]$name) { return @($Catalog.os | Where-Object { $_.name -ceq $name })[0] }
function Get-DistEntry([string]$osName, [string]$distName) {
  return @(Get-Dists (Get-OsEntry $osName) | Where-Object { $_.description -ceq $distName })[0]
}
function Get-VersionEntry([string]$osName, [string]$distName, [string]$ver) {
  $d = Get-DistEntry $osName $distName
  $prop = $d.versions.PSObject.Properties[$ver]
  if (-not $prop) { return $null }
  return @($prop.Value)[0]
}

# The version field names the ISO directory and the renamed file, e.g. 26-04-LTS for 26.04.
function Get-VersionName([string]$osName, [string]$distName, [string]$ver) {
  $v = Get-VersionEntry $osName $distName $ver
  if ($v -and $v.version) { return [string]$v.version }
  return $ver
}

function Get-Field($entry, [string]$name) {
  if ($entry.PSObject.Properties[$name] -and $null -ne $entry.$name) { return [string]$entry.$name }
  return ""
}

function Test-Url([string]$Url) {
  if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
    & curl.exe -fsSL -o NUL --head $Url 2>$null
    return $LASTEXITCODE -eq 0
  }
  try {
    Invoke-WebRequest -Uri $Url -Method Head -UseBasicParsing -MaximumRedirection 10 | Out-Null
    return $true
  } catch {
    return $false
  }
}

# Downloads a URL to a file, removing a partial file on failure.
function Invoke-Download([string]$Destination, [string]$Url) {
  $ok = $false
  if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
    & curl.exe -fL -o $Destination $Url
    $ok = $LASTEXITCODE -eq 0
  } else {
    try {
      Invoke-WebRequest -Uri $Url -OutFile $Destination -UseBasicParsing
      $ok = $true
    } catch {
      $ok = $false
    }
  }
  if (-not $ok) { Remove-Item -LiteralPath $Destination -Force -ErrorAction SilentlyContinue }
  return $ok
}

# Finds the checksum for a file in a "hash  file" or "ALGO (file) = hash" list.
function Get-ChecksumFromList([string]$Path, [string]$Name) {
  foreach ($line in Get-Content -LiteralPath $Path) {
    $f = @($line.Trim() -split '\s+')
    if ($f.Count -ge 2 -and ($f[-1] -ceq $Name -or $f[-1] -ceq "*$Name")) { return $f[0].ToLower() }
    if ($f.Count -ge 4 -and $f[1] -ceq "($Name)" -and $f[2] -eq "=") { return $f[3].ToLower() }
  }
  return ""
}

function Get-Checksum([string]$Algorithm, [string]$Path) {
  if (-not $HashAlgorithms.ContainsKey($Algorithm)) {
    Write-Err "Get-FileHash does not support the $Algorithm checksum."
    return ""
  }
  return (Get-FileHash -LiteralPath $Path -Algorithm $HashAlgorithms[$Algorithm]).Hash.ToLower()
}

function ConvertTo-Slug([string]$s) { return ($s.ToLower() -replace ' ', '-') }

function Rename-Iso($ctx) {
  $suffix = switch ($ctx.Arch) { "amd64" { "x86-64" } "arm64" { "aarch64" } default { $null } }
  if (-not $suffix) { Write-Err "Unsupported architecture: $($ctx.Arch)"; return }
  $newName = ConvertTo-Slug "$($ctx.Dist)-$($ctx.VersionName)-$suffix.iso"
  try {
    Move-Item -LiteralPath $ctx.FullPath -Destination (Join-Path $ctx.Dir $newName) -Force
    Write-Info "Renaming: $($ctx.FileName) => $newName."
  } catch {
    Write-Err "Failed to rename $($ctx.FullPath)."
  }
}

# Returns 0 when the ISO is downloaded or already matches, 1 on failure, and 2
# to go back to the distribution menu.
function Invoke-IsoDownload([string]$osName, [string]$distName, [string]$ver, [string]$archName) {
  $v = Get-VersionEntry $osName $distName $ver
  $entry = @($v.architectures | Where-Object { $_.architecture -ceq $archName })[0]
  $checksumValue = Get-Field $entry "checksum"
  $algorithm = (Get-Field $entry "checksum_algorithm").ToLower()
  $versionName = Get-VersionName $osName $distName $ver
  $dir = Join-Path $IsoBasePath (Join-Path (ConvertTo-Slug $osName) (Join-Path (ConvertTo-Slug $distName) (Join-Path (ConvertTo-Slug $versionName) $archName)))

  $link = Get-Field $entry "download_link"
  $fileName = Get-Field $entry "filename"
  if (-not $fileName) { $fileName = [System.IO.Path]::GetFileName(($link -split '\?')[0]) }
  if (-not (Test-Url $link)) {
    Write-Host ""
    Write-Warn "Invalid Data: Inaccessible URL in the catalogue: $link"
    return 1
  }
  $fullPath = Join-Path $dir $fileName
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  $ctx = @{ Dist = $distName; Arch = $archName; VersionName = $versionName; Dir = $dir; FileName = $fileName; FullPath = $fullPath }

  # Find the expected checksum before downloading.
  $checksumFile = $null
  if ($checksumValue -match '^https?://') {
    $checksumFile = Join-Path $dir "checksum"
    if (-not (Invoke-Download $checksumFile $checksumValue)) {
      Write-Err "Failed to download the checksum file: $checksumValue."
      return 1
    }
    $expected = Get-ChecksumFromList $checksumFile $fileName
    if (-not $expected) {
      Write-Err "No checksum for $fileName in $checksumValue."
      return 1
    }
  } else {
    $expected = $checksumValue.ToLower()
  }

  # Reuse a matching file, or ask before replacing an existing one.
  if (Test-Path -LiteralPath $fullPath) {
    Write-Host ""
    Write-Warn "Existing ISO file found: $fullPath"
    if ($expected -and (Get-Checksum $algorithm $fullPath) -eq $expected) {
      Write-Info "The existing file matches the checksum. Skipping the download."
      if ($RenameIso) { Rename-Iso $ctx }
      return 0
    }
    if ($expected) { Write-Warn "Checksum does not match. The file may be corrupted." }
    if (-not $AutoContinue) {
      while ($true) {
        $action = Read-Host "Would you like to (c)ontinue, go (b)ack, or (q)uit?"
        Write-Log "info" "User selected: $action"
        if ($action -match '^[cC]') { break }
        if ($action -match '^[qQ]') { exit 0 }
        if ($action -match '^[bB]') { return 2 }
      }
    }
  }

  Write-Host ""
  Write-Info "Downloading: $fileName => $dir." Green
  Write-Host ""
  if (-not (Invoke-Download $fullPath $link)) {
    Write-Err "Download failed for $link."
    return 1
  }

  if (-not $expected) {
    # The Microsoft Evaluation Center does not publish checksums.
    Write-Host ""
    Write-Warn "No checksum is published for $fileName. Skipping verification."
    if ($RenameIso) { Rename-Iso $ctx }
    return 0
  }

  $actual = Get-Checksum $algorithm $fullPath
  Write-Host ""
  Write-Info "Verifying: $algorithm checksum for $fileName." Green
  if ($actual -and $actual -eq $expected) {
    Write-Info "Verification of checksum successful for $fileName."
    Write-Info "        - Expected: $expected"
    Write-Info "        - Actual:   $actual"
    Write-Host ""
    if ($RenameIso) { Rename-Iso $ctx }
    return 0
  }

  Write-Err "Verification of checksum failed for $fileName."
  Write-Info "        - Expected: $expected"
  Write-Info "        - Actual:   $actual"
  Write-Err "Download failed for $distName $ver $archName."
  if ($CleanupFailed) {
    foreach ($p in @($fullPath, $checksumFile)) {
      if (-not $p) { continue }
      Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
      if (Test-Path -LiteralPath $p) { Write-Info "        - Failed to remove: $p." } else { Write-Info "        - Removed: $p." }
    }
  }
  Write-Host ""
  return 1
}

# Steps through the menus and the download. Going back clears the selection for
# that menu and the ones after it.
function Invoke-ChooseAndDownload {
  $state = "os"
  while ($true) {
    switch ($state) {
      "os" {
        $script:OS = Select-Item -Noun "OS" -Option "-OS" -Preset $script:OS -Items @($Catalog.os | ForEach-Object { $_.name }) `
          -Heading "Select a guest operating system" -Prompt "Select a guest operating system" -Extra info
        $state = "dist"
      }
      "dist" {
        $kind = if ($script:OS -eq "Windows") { "$($script:OS) type" } else { "$($script:OS) distribution" }
        $items = @(Get-Dists (Get-OsEntry $script:OS) | ForEach-Object { $_.description } | Sort-Object)
        $pick = Select-Item -Noun "distribution" -Option "-Dist" -Preset $script:Dist -Items $items `
          -Heading "Select a $kind" -Prompt "Enter a number of the $kind" -Extra back
        if ($null -eq $pick) { $script:OS = ""; $script:Dist = ""; $script:Version = ""; $script:Arch = ""; $state = "os" }
        else { $script:Dist = $pick; $state = "version" }
      }
      "version" {
        $d = Get-DistEntry $script:OS $script:Dist
        $items = @(Sort-Versions @($d.versions.PSObject.Properties | ForEach-Object { $_.Name }))
        $pick = Select-Item -Noun "version" -Option "-Version" -Preset $script:Version -Items $items `
          -Heading "Select a version" -Prompt "Select a version" -Prefix "$($script:Dist) " -Extra back
        if ($null -eq $pick) { $script:Dist = ""; $script:Version = ""; $script:Arch = ""; $state = "dist" }
        else { $script:Version = $pick; $state = "arch" }
      }
      "arch" {
        $v = Get-VersionEntry $script:OS $script:Dist $script:Version
        $items = @($v.architectures | ForEach-Object { $_.architecture })
        if ($items.Count -eq 1 -and -not $script:Arch) { $script:Arch = $items[0]; $state = "download"; break }
        $pick = Select-Item -Noun "architecture" -Option "-Arch" -Preset $script:Arch -Items $items `
          -Heading "Select an architecture" -Prompt "Select an architecture" -Extra back
        if ($null -eq $pick) { $script:Version = ""; $script:Arch = ""; $state = "version" }
        else { $script:Arch = $pick; $state = "download" }
      }
      "download" {
        $status = Invoke-IsoDownload $script:OS $script:Dist $script:Version $script:Arch
        if ($status -eq 2) { $script:Dist = ""; $script:Version = ""; $script:Arch = ""; $state = "dist" }
        else { return $status }
      }
    }
  }
}

while ($true) {
  $status = Invoke-ChooseAndDownload

  # With -AutoContinue, download a single ISO and exit with its status.
  if ($AutoContinue) { exit $status }

  if ($status -eq 0) { Write-Info "Download completed successfully for $OS $Dist $Version $Arch." }

  while ($true) {
    $action = Read-Host "Would you like to (c)ontinue or (q)uit?"
    Write-Log "info" "User selected: $action"
    if ($action -match '^[cC]') { $OS = ""; $Dist = ""; $Version = ""; $Arch = ""; break }
    if ($action -match '^[qQ]') { exit 0 }
  }
}
