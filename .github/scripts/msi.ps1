# The MSI of a release, on Windows: install, run, upgrade from the previous release, refuse a downgrade, remove.
#   msi.ps1 -Msi <new.msi> -Version <x.y.z> [-PreviousMsi <older.msi>] [-Arch x64|arm64]
# Per user: nothing here needs administrator rights beyond what the runner already has. Exit code 1 on failure.
param(
  [Parameter(Mandatory)] [string] $Msi,
  [Parameter(Mandatory)] [string] $Version,
  [string] $PreviousMsi = "",
  [string] $Arch = "x64"
)
$ErrorActionPreference = "Stop"
$scripts = Split-Path -Parent $MyInvocation.MyCommand.Path
$installDir = Join-Path $env:LOCALAPPDATA "Programs\Pupitre"
$exe = Join-Path $installDir "pupitre.exe"
$shortcut = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs\Pupitre.lnk"
$failed = $false
function Check($ok, $what) { if ($ok) { Write-Host "ok: $what" } else { Write-Host "FAIL: $what"; $script:failed = $true } }
function Msi($arguments, $log) {
  $p = Start-Process msiexec.exe -ArgumentList ($arguments + @("/qn", "/norestart", "/l*v", "`"$log`"")) -Wait -PassThru
  return $p.ExitCode
}
# The "installed apps" entries: a per-user install is listed under HKCU, but an elevated session
# (a CI runner is an administrator) may have it listed under HKLM; both are read.
$uninstallKeys = @(
  "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*",
  "HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*",
  "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*"
)
function Entries() {
  Get-ItemProperty $uninstallKeys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -eq "Pupitre" }
}
function ShowEntries($label) {
  # What the registry holds about Pupitre, to understand a failed check.
  Write-Host "--- $label"
  Get-ItemProperty $uninstallKeys -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like "*upitre*" -or $_.Publisher -like "*Jouvie*" } |
    ForEach-Object { Write-Host "  $($_.PSPath) | $($_.DisplayName) | $($_.DisplayVersion) | $($_.Publisher)" }
}
$logs = Join-Path $env:RUNNER_TEMP "msi-logs"
New-Item -ItemType Directory -Force $logs | Out-Null

if ($PreviousMsi) {
  Check ((Msi @("/i", "`"$PreviousMsi`"") "$logs\previous.log") -eq 0) "the previous version installs"
  $before = (Get-Item $exe).VersionInfo.ProductVersion
  Write-Host "previous version installed: $before"
  Check ($before -notlike "$Version*") "the previous version is not the one under test ($before)"
}

# Install (or upgrade the previous one in place).
Check ((Msi @("/i", "`"$Msi`"") "$logs\install.log") -eq 0) "the MSI installs (or upgrades) without a window and without elevation"
Check (Test-Path $exe) "pupitre.exe is in $installDir"
Check (Test-Path $shortcut) "the Start menu shortcut exists"
$entries = @(Entries)
if ($entries.Count -ne 1) { ShowEntries "registry after the install" }
Check ($entries.Count -eq 1) "exactly one 'Pupitre' entry in the installed apps (found $($entries.Count))"
if ($entries.Count -ge 1) {
  Check ($entries[0].DisplayVersion -eq $Version) "the installed version is $Version (found $($entries[0].DisplayVersion))"
  Check ($entries[0].Publisher -like "*Jouvie*") "the publisher is shown (found '$($entries[0].Publisher)')"
}

# The program itself: machine type, version resource, signature (informative), and it starts.
$bytes = [System.IO.File]::ReadAllBytes($exe)
$peOffset = [BitConverter]::ToInt32($bytes, 0x3C)
$machine = [BitConverter]::ToUInt16($bytes, $peOffset + 4)
$expected = if ($Arch -eq "arm64") { 0xAA64 } else { 0x8664 }
Check ($machine -eq $expected) ("the program is built for {0} (machine type 0x{1:X})" -f $Arch, $machine)
$info = (Get-Item $exe).VersionInfo
Check ($info.ProductVersion -like "$Version*") "the version resource says $Version (found $($info.ProductVersion))"
Check ($info.CompanyName -like "*Jouvie*") "the version resource names the publisher (found '$($info.CompanyName)')"
$signature = Get-AuthenticodeSignature $exe
Write-Host "Authenticode: $($signature.Status) (informative: the files are signed only when the author has a certificate)"
& "$scripts\smoke.ps1" -Program $exe -Channel "WindowsMsi"
Check ($LASTEXITCODE -eq 0) "the installed program starts and detects the MSI channel"

if ($PreviousMsi) {
  # An older MSI over a newer one must be refused (MajorUpgrade, DowngradeErrorMessage).
  $code = Msi @("/i", "`"$PreviousMsi`"") "$logs\downgrade.log"
  Check ($code -ne 0) "installing the previous version over this one is refused (exit code $code)"
  $kept = (Get-Item $exe).VersionInfo.ProductVersion
  Check ($kept -like "$Version*") "the installed program is still $Version after the refusal (found $kept)"
}

# Remove.
Check ((Msi @("/x", "`"$Msi`"") "$logs\uninstall.log") -eq 0) "the MSI uninstalls"
Check (-not (Test-Path $exe)) "pupitre.exe is gone"
Check (-not (Test-Path $installDir)) "no empty Pupitre folder is left"
Check (-not (Test-Path $shortcut)) "the Start menu shortcut is gone"
Check (@(Entries).Count -eq 0) "the installed apps list no longer shows Pupitre"
if ($failed) { exit 1 }
exit 0
