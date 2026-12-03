# Starts a Pupitre program on Windows and checks it really came up:
#   smoke.ps1 -Program <exe> -Channel <WindowsMsi|WindowsPortable|Unmanaged> [-DataDir <folder>] [-Seconds 12]
# Without -DataDir the program gets an empty data folder of its own (PUPITRE_DATA_DIR / PUPITRE_CACHE_DIR);
# with -DataDir "portable" it is left alone, as a portable copy must find its folder by itself (portable.ps1).
# Checked after -Seconds: the process is still alive, the database exists, the log says
# "install channel: <Channel> (", no crash report, no panic. Exit code 1 on any failure.
# -Shot <file.png> (or the SHOT_DIR folder) takes a picture of the whole screen and of the program's own window
# after -Seconds; a program with no window, or a window of one flat colour, fails (the screen alone is only
# reported: a runner's desktop may show something else).
param(
  [Parameter(Mandatory)] [string] $Program,
  [Parameter(Mandatory)] [string] $Channel,
  [string] $DataDir = "",
  [int] $Seconds = 12,
  [string] $Shot = ""
)
$ErrorActionPreference = "Stop"

if ($DataDir -eq "portable") {
  $data = Join-Path (Split-Path -Parent $Program) "pupitre-data"
} else {
  $work = Join-Path ([System.IO.Path]::GetTempPath()) ("pupitre-smoke-" + [guid]::NewGuid())
  $data = if ($DataDir) { $DataDir } else { Join-Path $work "data" }
  $env:PUPITRE_DATA_DIR = $data
  $env:PUPITRE_CACHE_DIR = Join-Path $work "cache"
}

function Fail($message) {
  Write-Host "FAIL: $message"
  Get-ChildItem -Path (Join-Path $data "logs") -Filter "pupitre*.log" -ErrorAction SilentlyContinue |
    ForEach-Object { Get-Content $_.FullName | ForEach-Object { Write-Host "  log | $_" } }
  exit 1
}

$process = Start-Process -FilePath $Program -PassThru
for ($i = 0; $i -lt $Seconds; $i++) {
  Start-Sleep -Seconds 1
  if ($process.HasExited) { Fail "the program stopped by itself (exit code $($process.ExitCode))" }
}
if (-not $Shot -and $env:SHOT_DIR) { $Shot = Join-Path $env:SHOT_DIR "$Channel-$(Get-Date -Format HHmmss).png" }
if ($Shot) {
  try {
  Add-Type -AssemblyName System.Windows.Forms, System.Drawing
  New-Item -ItemType Directory -Force (Split-Path -Parent $Shot) | Out-Null
  $screen = [System.Windows.Forms.SystemInformation]::VirtualScreen
  $bitmap = New-Object System.Drawing.Bitmap $screen.Width, $screen.Height
  $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
  $graphics.CopyFromScreen($screen.Left, $screen.Top, 0, 0, $bitmap.Size)
  $bitmap.Save($Shot, [System.Drawing.Imaging.ImageFormat]::Png)
  # Distinct colours on a coarse grid of the screen: one flat colour gives 1.
  $colours = @{}
  for ($x = 0; $x -lt $bitmap.Width; $x += 16) { for ($y = 0; $y -lt $bitmap.Height; $y += 16) { $colours[$bitmap.GetPixel($x, $y).ToArgb()] = 1 } }
  $graphics.Dispose(); $bitmap.Dispose()
  # The program's own window, drawn by Windows itself (PrintWindow): it shows the program even when something
  # else covers the screen (a first-run screen of a runner, a console).
  try {
  if (-not ("Win" -as [type])) {
    $code = @"
using System; using System.Runtime.InteropServices;
public static class Win {
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
}
"@
    Add-Type -TypeDefinition $code
  }
  $process.Refresh()
  if ($process.MainWindowHandle -eq [IntPtr]::Zero) { $script:noWindow = $true; Write-Host "the program has no main window" }
  else {
    $rect = New-Object Win+RECT
    [void][Win]::GetWindowRect($process.MainWindowHandle, [ref]$rect)
    $w = $rect.Right - $rect.Left; $h = $rect.Bottom - $rect.Top
    $own = New-Object System.Drawing.Bitmap $w, $h
    $g = [System.Drawing.Graphics]::FromImage($own); $dc = $g.GetHdc()
    [void][Win]::PrintWindow($process.MainWindowHandle, $dc, 2)
    $g.ReleaseHdc($dc); $g.Dispose()
    $window = $Shot -replace "\.png$", "-window.png"
    $own.Save($window, [System.Drawing.Imaging.ImageFormat]::Png)
    $ownColours = @{}
    for ($x = 0; $x -lt $own.Width; $x += 16) { for ($y = 0; $y -lt $own.Height; $y += 16) { $ownColours[$own.GetPixel($x, $y).ToArgb()] = 1 } }
    $own.Dispose()
    if ($ownColours.Count -lt 4) { $script:flatWindow = $true }
    Write-Host "window: $window (${w}x${h}, title '$($process.MainWindowTitle)')"
  }
  } catch { Write-Host "info: the window cannot be captured ($($_.Exception.Message))" }
  Write-Host "screenshot: $Shot ($($colours.Count) distinct colours on the grid)"
  # Reported, not required: a runner's desktop is not always what a user's is (to be tightened by looking at the pictures).
  if ($colours.Count -lt 4) { Write-Host "info: the screen is one flat colour: the window drew nothing, or the runner cannot show it" }
  } catch { Write-Host "info: the screen cannot be captured here ($($_.Exception.Message))" }
}
# Closed politely (the window), then killed if it stays.
[void]$process.CloseMainWindow()
if (-not $process.WaitForExit(5000)) { Stop-Process -Id $process.Id -Force }

# Seen on the runners (x64 and arm64): the window exists and is drawn. If it ever is not, that is a failure.
if ($noWindow) { Fail "the program has no main window" }
if ($flatWindow) { Fail "the window of the program is one flat colour: it drew nothing" }
if (-not (Test-Path (Join-Path $data "library.db"))) { Fail "no database in $data" }
$logs = Get-ChildItem -Path (Join-Path $data "logs") -Filter "pupitre*.log" -ErrorAction SilentlyContinue
if (-not $logs) { Fail "no log file" }
if (Get-ChildItem -Path (Join-Path $data "logs") -Filter "crash-*.txt" -ErrorAction SilentlyContinue) { Fail "a crash report was written" }
$text = ($logs | ForEach-Object { Get-Content $_.FullName }) -join "`n"
if ($text -notmatch [regex]::Escape("install channel: $Channel (")) { Fail "the log does not say 'install channel: $Channel'" }
if ($text -match "panicked") { Fail "a panic is in the log" }
Write-Host "OK: $Program runs, channel $Channel"
# Said out loud: a caller reads $LASTEXITCODE, which a script only sets with an explicit exit.
exit 0
