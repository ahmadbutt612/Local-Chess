# Builds Local Chess for Android and Windows and publishes a GitHub release
# that the in-app updater picks up (it reads version.json from the latest
# release).
#
#   powershell -ExecutionPolicy Bypass -File tool\release.ps1 -NotesFile notes.md
#
# Options:
#   -Notes "text" / -NotesFile file   "What's new", shown in the update dialog
#   -MinVersion 1.1.0                 force older apps to update (only when the
#                                     network protocol changed incompatibly)
#   -NoPublish                        build dist\ only, don't create the release
#   -SkipBuild                        reuse the builds already in build\
#
# Bump `version:` in pubspec.yaml (and kAppVersion/kAppBuild in
# lib/src/version.dart) first, commit and push, then run this.
#
# Needs: Flutter, Inno Setup 6, the signing key (android/key.properties),
# and GitHub CLI logged in once with `gh auth login`.
param(
  [string]$Notes = '',
  [string]$NotesFile = '',
  [string]$MinVersion = '1.0.0',
  [switch]$NoPublish,
  [switch]$SkipBuild
)
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

function Step($text) { Write-Host "`n== $text" -ForegroundColor Cyan }
function Sha256($path) { (Get-FileHash -Algorithm SHA256 $path).Hash.ToLower() }

# ---- version (from pubspec.yaml: "version: 1.1.0+2")
$line = Get-Content pubspec.yaml | Where-Object { $_ -match '^version:' } | Select-Object -First 1
if ($line -notmatch '^version:\s*(\d+\.\d+\.\d+)\+(\d+)') { throw 'Could not read version from pubspec.yaml' }
$Version = $Matches[1]
$Build = [int]$Matches[2]
$dartVersion = Get-Content lib\src\version.dart -Raw
if ($dartVersion -notmatch "kAppVersion = '$([regex]::Escape($Version))'" -or $dartVersion -notmatch "kAppBuild = $Build;") {
  throw "lib\src\version.dart does not match pubspec.yaml ($Version+$Build). Update both."
}
Write-Host "Local Chess $Version (build $Build)"

if ($NotesFile) { $Notes = Get-Content $NotesFile -Raw }
$Notes = "$Notes".Trim()

# ---- GitHub CLI
$gh = $null
if (-not $NoPublish) {
  $gh = (Get-Command gh -ErrorAction SilentlyContinue).Source
  if (-not $gh -and (Test-Path "$env:ProgramFiles\GitHub CLI\gh.exe")) { $gh = "$env:ProgramFiles\GitHub CLI\gh.exe" }
  if (-not $gh -and (Test-Path "$env:LOCALAPPDATA\Programs\GitHub CLI\gh.exe")) { $gh = "$env:LOCALAPPDATA\Programs\GitHub CLI\gh.exe" }
  if (-not $gh) {
    # winget's per-user install
    $gh = Get-ChildItem "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\GitHub.cli_*\bin\gh.exe" -ErrorAction SilentlyContinue |
      Select-Object -First 1 -ExpandProperty FullName
  }
  if (-not $gh) { throw 'GitHub CLI (gh) not found. Install it, run "gh auth login", or use -NoPublish.' }
  & $gh auth status *> $null
  if ($LASTEXITCODE -ne 0) { throw 'GitHub CLI is not logged in. Run "gh auth login" once.' }
  # gh prints "release not found" on stderr; with $ErrorActionPreference=Stop
  # Windows PowerShell would treat that as a failure, so relax it here.
  $prevEap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
  & $gh release view "v$Version" *> $null
  $exists = ($LASTEXITCODE -eq 0)
  $ErrorActionPreference = $prevEap
  if ($exists) { throw "Release v$Version already exists. Bump the version first." }
  $status = git status --porcelain --untracked-files=no
  if ($status) { Write-Warning 'There are uncommitted changes; the release tag will point at the last pushed commit.' }
}

# ---- builds
if (-not $SkipBuild) {
  Step 'Stockfish'
  & powershell -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot\fetch_stockfish.ps1"
  if ($LASTEXITCODE -ne 0) { throw 'fetch_stockfish.ps1 failed' }

  Step 'Android APK'
  & flutter build apk --release --target-platform android-arm,android-arm64
  if ($LASTEXITCODE -ne 0) { throw 'APK build failed' }

  Step 'Windows'
  & flutter build windows --release
  if ($LASTEXITCODE -ne 0) { throw 'Windows build failed' }
}

$dist = Join-Path $Root 'dist'
New-Item -ItemType Directory -Force $dist | Out-Null
Get-ChildItem $dist -File | Remove-Item -Force

Step 'Installer'
$iscc = @("$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe", "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 6\ISCC.exe") |
  Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) { throw 'Inno Setup 6 (ISCC.exe) not found.' }
& $iscc /Q "/DAppVersion=$Version" installer\LocalChess.iss
if ($LASTEXITCODE -ne 0) { throw 'Installer build failed' }

Step 'Portable zip'
$stageRoot = Join-Path ([IO.Path]::GetTempPath()) 'localchess-portable'
if (Test-Path $stageRoot) { Remove-Item -Recurse -Force $stageRoot }
$stage = Join-Path $stageRoot 'Local Chess'
New-Item -ItemType Directory -Force $stage | Out-Null
Copy-Item "build\windows\x64\runner\Release\*" $stage -Recurse
Copy-Item "installer\crt\*.dll" $stage
# Windows' bsdtar writes zip files (-a picks the format from .zip); it is
# much faster and more reliable than Compress-Archive for 100 MB files.
& "$env:SystemRoot\System32\tar.exe" -a -c -f "$dist\LocalChess-Windows-Portable.zip" -C $stageRoot 'Local Chess'
if ($LASTEXITCODE -ne 0) { throw 'Could not create the portable zip' }
Remove-Item -Recurse -Force $stageRoot

Copy-Item build\app\outputs\flutter-apk\app-release.apk "$dist\LocalChess.apk"

Step 'version.json'
function FileEntry($name) {
  $p = Join-Path $dist $name
  [ordered]@{ name = $name; size = (Get-Item $p).Length; sha256 = (Sha256 $p) }
}
$info = [ordered]@{
  version    = $Version
  build      = $Build
  minVersion = $MinVersion
  date       = (Get-Date -Format 'yyyy-MM-dd')
  notes      = $Notes
  files      = [ordered]@{
    android         = FileEntry 'LocalChess.apk'
    windows         = FileEntry 'LocalChess-Setup.exe'
    windowsPortable = FileEntry 'LocalChess-Windows-Portable.zip'
  }
}
$json = $info | ConvertTo-Json -Depth 5
[IO.File]::WriteAllText("$dist\version.json", $json, (New-Object Text.UTF8Encoding $false))
Get-ChildItem $dist | Format-Table Name, @{n = 'MB'; e = { [math]::Round($_.Length / 1MB, 1) } } -AutoSize

if ($NoPublish) { Write-Host "Built in dist\. Not published (-NoPublish)."; exit 0 }

Step "GitHub release v$Version"
$notesPath = Join-Path $dist 'release-notes.md'
$body = if ($Notes) { $Notes } else { "Local Chess $Version" }
$body += "`n`n**Downloads:** LocalChess.apk (Android 7+, 64-bit for analysis), LocalChess-Setup.exe (Windows installer), LocalChess-Windows-Portable.zip (Windows, no install). Installed apps update themselves."
[IO.File]::WriteAllText($notesPath, $body, (New-Object Text.UTF8Encoding $false))
$ErrorActionPreference = 'Continue'   # gh writes progress to stderr
& $gh release create "v$Version" `
  "$dist\LocalChess.apk" "$dist\LocalChess-Setup.exe" "$dist\LocalChess-Windows-Portable.zip" "$dist\version.json" `
  --title "Local Chess $Version" --notes-file $notesPath --latest
$ErrorActionPreference = 'Stop'
if ($LASTEXITCODE -ne 0) { throw 'gh release create failed' }
Remove-Item $notesPath
Write-Host "Published: https://github.com/ahmadbutt612/Local-Chess/releases/tag/v$Version" -ForegroundColor Green
