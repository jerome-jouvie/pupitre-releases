# The portable archive and the bare program of a release, on Windows.
#   portable.ps1 -Zip <...-portable.zip> -Exe <bare .exe>
# Checks that the archive holds pupitre.exe and portable.txt, that the program then keeps ALL its data in
# pupitre-data next to it and writes nothing in the profile, and that the bare program (no marker) uses
# the profile and is not managed. Exit code 1 on failure.
param(
  [Parameter(Mandatory)] [string] $Zip,
  [Parameter(Mandatory)] [string] $Exe
)
$ErrorActionPreference = "Stop"
$scripts = Split-Path -Parent $MyInvocation.MyCommand.Path
$failed = $false
function Check($ok, $what) { if ($ok) { Write-Host "ok: $what" } else { Write-Host "FAIL: $what"; $script:failed = $true } }
function ProfileFolders() {
  @($env:APPDATA, $env:LOCALAPPDATA) | ForEach-Object {
    Get-ChildItem $_ -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like "*pupitre*" -and $_.Name -ne "Programs" }
  } | ForEach-Object { $_.FullName }
}

$dir = Join-Path $env:RUNNER_TEMP "portable"
Remove-Item -Recurse -Force $dir -ErrorAction SilentlyContinue
Expand-Archive -Path $Zip -DestinationPath $dir
Check (Test-Path (Join-Path $dir "pupitre.exe")) "the archive holds pupitre.exe"
Check (Test-Path (Join-Path $dir "portable.txt")) "the archive holds portable.txt"

$before = @(ProfileFolders)
& "$scripts\smoke.ps1" -Program (Join-Path $dir "pupitre.exe") -Channel "WindowsPortable" -DataDir "portable"
Check ($LASTEXITCODE -eq 0) "the portable program starts and detects the portable channel"
Check (Test-Path (Join-Path $dir "pupitre-data\library.db")) "its database is in pupitre-data next to it"
$after = @(ProfileFolders)
Check ($after.Count -eq $before.Count) "nothing was written in %APPDATA% or %LOCALAPPDATA% (new: $(@($after | Where-Object { $_ -notin $before }) -join ', '))"

# The bare program has no marker: not portable, not managed.
$bare = Join-Path $env:RUNNER_TEMP "bare\pupitre.exe"
New-Item -ItemType Directory -Force (Split-Path -Parent $bare) | Out-Null
Copy-Item $Exe $bare
& "$scripts\smoke.ps1" -Program $bare -Channel "Unmanaged"
Check ($LASTEXITCODE -eq 0) "the bare program starts and is not managed"
if ($failed) { exit 1 }
exit 0
