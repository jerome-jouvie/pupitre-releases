# The update of an installed PREVIOUS release on Windows, driven by its own command:
#   update.ps1 -Program <pupitre.exe> -Channel <WindowsMsi|WindowsPortable> -Latest <x.y.z> [-DataDir portable]
# `pupitre.exe --update` (D169) looks for the latest release, downloads the file of this installation, checks its
# signed checksum and puts it in place (the portable program is replaced; the MSI is handed to msiexec, which
# upgrades the installed program). The release program has no console: the result is its exit code and its log.
# Checked: exit code 0 and "updated to" in the log; the program's version resource then says -Latest (for the
# MSI, once msiexec is done); the updated program starts (smoke.ps1). A release made before the command existed
# opens its window instead of answering: that is SKIP, not a failure. Exit code 1 on failure.
param(
  [Parameter(Mandatory)] [string] $Program,
  [Parameter(Mandatory)] [string] $Channel,
  [Parameter(Mandatory)] [string] $Latest,
  [string] $DataDir = ""
)
$ErrorActionPreference = "Stop"
$scripts = Split-Path -Parent $MyInvocation.MyCommand.Path
$work = Join-Path ([System.IO.Path]::GetTempPath()) ("pupitre-update-" + [guid]::NewGuid())
$data = Join-Path $work "data"
$env:PUPITRE_DATA_DIR = $data
$env:PUPITRE_CACHE_DIR = Join-Path $work "cache"

function Version() { (Get-Item $Program).VersionInfo.ProductVersion }
function Log() {
  Get-ChildItem (Join-Path $data "logs") -Filter "pupitre*.log" -ErrorAction SilentlyContinue |
    ForEach-Object { Get-Content $_.FullName }
}
function Run($arguments, $seconds) {
  # $true when the program ended by itself; its exit code is in $script:code.
  $p = Start-Process -FilePath $Program -ArgumentList $arguments -PassThru
  if ($p.WaitForExit($seconds * 1000)) { $script:code = $p.ExitCode; return $true }
  Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
  return $false
}

$before = Version
Write-Host "previous release: $before"
if ($before -like "$Latest*") { Write-Host "FAIL: the previous release is already $Latest"; exit 1 }

# A release that has the command answers and exits; one that has not opens its window and stays.
if (-not (Run "--update --check" 30)) {
  Write-Host "SKIP: this release has no --update command (it opened its window instead)"
  exit 0
}
Write-Host "--update --check: exit code $code"
Log | ForEach-Object { Write-Host "  log | $_" }

if (-not (Run "--update" 300)) { Write-Host "FAIL: --update did not end in 300 s"; exit 1 }
Write-Host "--update: exit code $code"
Log | ForEach-Object { Write-Host "  log | $_" }
if ($code -ne 0) { Write-Host "FAIL: --update ended with code $code"; exit 1 }
if ((Log) -notmatch "update: updated to ") { Write-Host "FAIL: the log does not say 'updated to'"; exit 1 }

if ($Channel -eq "WindowsMsi") {
  # msiexec runs on its own: wait for the installed program to change.
  for ($i = 0; $i -lt 90 -and (Version) -notlike "$Latest*"; $i++) { Start-Sleep -Seconds 2 }
}
$after = Version
if ($after -notlike "$Latest*") { Write-Host "FAIL: expected $Latest, the program says $after"; exit 1 }
Write-Host "ok: the program is now $after"
Get-ChildItem (Split-Path -Parent $Program) -Force | ForEach-Object { Write-Host "  folder | $($_.Name)" }
Start-Sleep -Seconds 3
if ($DataDir -eq "portable") {
  # A portable copy finds its own folder: the variables set above for the command must not reach it.
  Remove-Item Env:PUPITRE_DATA_DIR, Env:PUPITRE_CACHE_DIR -ErrorAction SilentlyContinue
  & "$scripts\smoke.ps1" -Program $Program -Channel $Channel -DataDir portable
}
else { & "$scripts\smoke.ps1" -Program $Program -Channel $Channel }
if ($LASTEXITCODE -ne 0) { Write-Host "FAIL: the updated program does not start"; exit 1 }
Write-Host "OK: updated from $before to $after"
exit 0
