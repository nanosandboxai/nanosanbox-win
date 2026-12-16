<#
.SYNOPSIS
  `winget install` from a local manifest, end to end, as the current user.

.DESCRIPTION
  Packs -Bin into a release-layout zip (or takes the release zip itself with
  -Zip), serves it on http://localhost, writes the manifests with
  New-WingetManifest.ps1, then: winget validate, winget install --manifest
  (which runs nanosb-win-setup.exe install), runs every command as a new
  terminal finds it on the user PATH, checks the DLLs sit next to it and
  the Apps & features entry, winget uninstall, and checks that the
  commands, the files, the Apps & features entry and the moved uninstaller
  are gone and the user PATH is exactly as before. Prints WINGET_TEST_OK.

  Needs no nanosandbox installed for the current user (it installs into
  the default home).

  Needs local manifests enabled once per machine (admin):
    winget settings --enable LocalManifestFiles
#>
param([string]$Bin, [string]$Zip, [int]$Port = 18731)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
function Assert($c, $m) { if (-not $c) { throw "ASSERT: $m" } }
function WG { & winget @args --disable-interactivity; $script:wgExit = $LASTEXITCODE }

$id = 'NanosandboxAI.Nanosandbox.Test'
$work = Join-Path ([IO.Path]::GetTempPath()) "nanosb-winget-$([guid]::NewGuid())"
$rel = Join-Path $work 'release'
New-Item -ItemType Directory -Force $rel | Out-Null
$zipFile = Join-Path $work 'nanosb-windows-amd64.zip'
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
if ($Zip) {
  Copy-Item $Zip $zipFile
  [IO.Compression.ZipFile]::ExtractToDirectory($zipFile, $rel)
} elseif ($Bin) {
  New-Item -ItemType Directory -Force (Join-Path $rel 'bin') | Out-Null
  Copy-Item (Join-Path $Bin '*') (Join-Path $rel 'bin')
  # What the installer verifies: SHA256SUMS and the version in BUILDINFO.txt.
  $sums = foreach ($f in Get-ChildItem -File (Join-Path $rel 'bin')) {
    '{0}  bin/{1}' -f (Get-FileHash -Algorithm SHA256 $f.FullName).Hash.ToLower(), $f.Name
  }
  [IO.File]::WriteAllLines((Join-Path $rel 'SHA256SUMS'), [string[]]$sums)
  [IO.File]::WriteAllLines((Join-Path $rel 'BUILDINFO.txt'), [string[]]@('nanosandbox 0.0.1 windows-amd64 (test-winget)'))
  # Entry names with '/', as the release zip has (package.ps1 runs on pwsh).
  # Windows PowerShell's Compress-Archive writes '\', and winget's archive
  # check (pure) refuses such a zip.
  $za = [IO.Compression.ZipFile]::Open($zipFile, 'Create')
  try {
    foreach ($f in Get-ChildItem -File -Recurse $rel) {
      $name = $f.FullName.Substring($rel.Length + 1).Replace('\', '/')
      [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($za, $f.FullName, $name) | Out-Null
    }
  } finally { $za.Dispose() }
} else { throw 'give -Bin or -Zip' }
$exes = @(Get-ChildItem (Join-Path $rel 'bin') -Filter *.exe | ForEach-Object BaseName)
$version = ((Get-Content (Join-Path $rel 'BUILDINFO.txt') -TotalCount 1) -split ' ')[1]
$nanosbHome = if ($env:NANOSB_HOME) { $env:NANOSB_HOME } else { Join-Path $env:USERPROFILE '.nanosandbox' }
if (Test-Path (Join-Path $nanosbHome 'install.json')) { throw "nanosandbox is installed in $nanosbHome; uninstall it first" }
$homeExisted = Test-Path $nanosbHome
$arpKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\nanosandbox'
if (Test-Path $arpKey) { throw "an Apps & features entry $arpKey exists; uninstall it first" }
function Get-Parked { @(Get-ChildItem -File ([IO.Path]::GetTempPath()) -Filter 'nanosb-uninstall-*.exe' -ErrorAction SilentlyContinue) }
$parkedBefore = @(Get-Parked | ForEach-Object FullName)

# Serve the zip (HttpListener on localhost needs no admin).
$server = Start-Job -ArgumentList $zipFile, $Port -ScriptBlock {
  param($zipFile, $port)
  $l = New-Object Net.HttpListener
  $l.Prefixes.Add("http://localhost:$port/")
  $l.Start()
  $bytes = [IO.File]::ReadAllBytes($zipFile)
  while ($true) {
    $ctx = $l.GetContext()
    $ctx.Response.ContentType = 'application/zip'
    $ctx.Response.ContentLength64 = $bytes.Length
    $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
    $ctx.Response.Close()
  }
}
try {
  Start-Sleep 2
  $m = Join-Path $work 'manifests'
  & (Join-Path $PSScriptRoot 'New-WingetManifest.ps1') -Zip $zipFile `
    -Url "http://localhost:$Port/nanosb-windows-amd64.zip" -OutDir $m -PackageIdentifier $id

  WG validate --manifest $m
  Assert ($wgExit -eq 0) "winget validate failed ($wgExit)"

  $pathBefore = [Environment]::GetEnvironmentVariable('Path', 'User')
  WG install --manifest $m --accept-package-agreements --accept-source-agreements
  Assert ($wgExit -eq 0) "winget install failed ($wgExit)"

  # A new terminal finds each command: the installer added <home>\bin to
  # the user PATH.
  $bin = Join-Path $nanosbHome 'bin'
  function Find-Command([string]$e) {
    $dirs = ([Environment]::GetEnvironmentVariable('Path', 'User') + ';' +
      [Environment]::GetEnvironmentVariable('Path', 'Machine')) -split ';' | Where-Object { $_ }
    foreach ($d in $dirs) {
      $p = Join-Path ([Environment]::ExpandEnvironmentVariables($d)) "$e.exe"
      if (Test-Path $p) { return $p }
    }
    return $null
  }
  $found = @{}
  foreach ($e in $exes) {
    $cmd = Find-Command $e
    Assert $cmd "command $e not found on the PATH"
    Assert ((Split-Path $cmd) -eq $bin) "command $e found at $cmd, not in $bin"
    $found[$e] = $cmd
    foreach ($dll in 'krun.dll', 'libkrunfw.dll') {
      if (Test-Path (Join-Path $rel "bin\$dll")) { Assert (Test-Path (Join-Path $bin $dll)) "$dll not next to $cmd" }
    }
    Write-Host "command ${e}: $cmd"
  }
  $arp = Get-ItemProperty $arpKey
  Assert ($arp.DisplayVersion -eq $version) "Apps & features version '$($arp.DisplayVersion)', expected $version"
  Assert ($arp.InstallLocation -eq $nanosbHome) "Apps & features location '$($arp.InstallLocation)'"
  Write-Host "Apps & features: $($arp.DisplayName) $($arp.DisplayVersion): $($arp.QuietUninstallString)"
  $listed = (& winget list --id $id --disable-interactivity --accept-source-agreements | Out-String)
  Assert ($listed -match [regex]::Escape($id)) "winget list does not show $id"
  if ($exes -contains 'nanosb-win-setup') {
    & $found['nanosb-win-setup'] check --json | Out-Null
    Assert ($LASTEXITCODE -eq 0) "nanosb-win-setup exited $LASTEXITCODE"
  }
  if ($exes -contains 'nanosb') {
    & $found['nanosb'] --version
    Assert ($LASTEXITCODE -eq 0) "nanosb --version exited $LASTEXITCODE"
  }

  # winget opens every configured source here; on a fresh machine the
  # msstore source first asks for its agreements, as install does.
  WG uninstall --manifest $m --accept-source-agreements
  Assert ($wgExit -eq 0) "winget uninstall failed ($wgExit)"
  foreach ($e in $exes) { Assert (-not (Find-Command $e)) "command $e left behind" }
  $pathAfter = [Environment]::GetEnvironmentVariable('Path', 'User')
  Assert ($pathAfter -eq $pathBefore) "user PATH not restored: '$pathAfter' vs '$pathBefore'"
  Assert (-not (Test-Path $arpKey)) "Apps & features entry left behind"
  Assert (-not (Test-Path $bin)) "$bin left behind"
  if (-not $homeExisted) { Assert (-not (Test-Path $nanosbHome)) "$nanosbHome left behind" }
  # The running uninstaller moved itself to %TEMP%; a helper deletes it
  # once it has exited.
  $deadline = (Get-Date).AddSeconds(30)
  do {
    $left = @(Get-Parked | Where-Object { $parkedBefore -notcontains $_.FullName })
    if (-not $left) { break }
    Start-Sleep 1
  } while ((Get-Date) -lt $deadline)
  Assert (-not $left) "uninstaller left behind: $($left.FullName -join ', ')"
  Write-Host 'WINGET_TEST_OK'
} finally {
  Stop-Job $server -ErrorAction SilentlyContinue; Remove-Job -Force $server -ErrorAction SilentlyContinue
  Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
}
