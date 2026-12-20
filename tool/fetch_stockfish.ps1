# Downloads the official Stockfish builds the app bundles, checks their SHA-256
# hashes, and puts them where the Android and Windows builds pick them up:
#   android/app/src/main/jniLibs/arm64-v8a/libstockfish.so
#   windows/engine/stockfish.exe (+ Copying.txt, the GPLv3 licence)
# They are ~100 MB each, so they are not kept in git.
#
# Usage:  powershell -ExecutionPolicy Bypass -File tool\fetch_stockfish.ps1 [-Force]
param([switch]$Force)
$ErrorActionPreference = 'Stop'

$Version = 'sf_19'
$Base = "https://github.com/official-stockfish/Stockfish/releases/download/$Version"
$Root = Split-Path -Parent $PSScriptRoot

$targets = @(
  @{ Archive = 'stockfish-android-arm64-universal.tar.gz'
     ArchiveSha = 'ebb24051aa4a222b4daaf049b882ecf1163d370c128fe02316602643f4d5e426'
     Member = 'stockfish/stockfish-android-arm64-universal'
     Sha = 'ffd8fc2004d3d19f9fdab95d84c92709aea92e8d3af405eda0b281b23cf1daf8'
     Dest = "$Root\android\app\src\main\jniLibs\arm64-v8a\libstockfish.so" },
  @{ Archive = 'stockfish-windows-x86-64-universal.zip'
     ArchiveSha = '3c8bf1f9ea66a09350a40df4f632288285ac206d99f33ab5842c408fc30b48a7'
     Member = 'stockfish/stockfish-windows-x86-64-universal.exe'
     Sha = '45bc8e4969147db9c2eb533810637994619bff0eacc81ccfd9854394901bcbd0'
     Dest = "$Root\windows\engine\stockfish.exe" }
)

function Get-Sha256($path) { (Get-FileHash -Algorithm SHA256 $path).Hash.ToLower() }

$tmp = Join-Path ([IO.Path]::GetTempPath()) "localchess-stockfish"
New-Item -ItemType Directory -Force $tmp | Out-Null

foreach ($t in $targets) {
  if ((Test-Path $t.Dest) -and -not $Force -and ((Get-Sha256 $t.Dest) -eq $t.Sha)) {
    Write-Host "OK      $($t.Dest)"
    continue
  }
  $archive = Join-Path $tmp $t.Archive
  if (-not (Test-Path $archive) -or (Get-Sha256 $archive) -ne $t.ArchiveSha) {
    Write-Host "GET     $Base/$($t.Archive)"
    & curl.exe -sSfL -o $archive "$Base/$($t.Archive)"
    if ($LASTEXITCODE -ne 0) { throw "Download failed: $($t.Archive)" }
  }
  if ((Get-Sha256 $archive) -ne $t.ArchiveSha) { throw "Checksum mismatch: $($t.Archive)" }

  $out = Join-Path $tmp ([IO.Path]::GetFileNameWithoutExtension($t.Archive))
  if (Test-Path $out) { Remove-Item -Recurse -Force $out }
  New-Item -ItemType Directory -Force $out | Out-Null
  # Windows' own bsdtar (Git's GNU tar mistakes "C:" for a remote host).
  & "$env:SystemRoot\System32\tar.exe" -xf $archive -C $out $t.Member 'stockfish/Copying.txt'
  if ($LASTEXITCODE -ne 0) { throw "Could not unpack $($t.Archive)" }

  $bin = Join-Path $out $t.Member
  if ((Get-Sha256 $bin) -ne $t.Sha) { throw "Checksum mismatch: $($t.Member)" }
  New-Item -ItemType Directory -Force (Split-Path $t.Dest) | Out-Null
  Copy-Item $bin $t.Dest -Force
  Copy-Item (Join-Path $out 'stockfish/Copying.txt') (Join-Path (Split-Path $t.Dest) 'Copying.txt') -Force
  Write-Host "PLACED  $($t.Dest)"
}
# The licence must not sit in jniLibs (only lib*.so belongs there); the app
# shows it from assets instead.
$jniLicence = "$Root\android\app\src\main\jniLibs\arm64-v8a\Copying.txt"
if (Test-Path $jniLicence) { Move-Item $jniLicence "$Root\assets\licenses\stockfish-COPYING.txt" -Force }
