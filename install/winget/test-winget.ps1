<#
.SYNOPSIS
  `winget install` from a local manifest, end to end, as the current user.

.DESCRIPTION
  Packs -Bin into a release-layout zip (or takes the release zip itself with
  -Zip), serves it on http://localhost, writes
  the manifests with New-WingetManifest.ps1, then: winget validate, winget
  install --manifest, runs every command through winget's
  alias, checks the DLLs sit next to the real executable, winget uninstall,
  and checks the aliases are gone. Prints WINGET_TEST_OK on success.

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
  & (Join-Path $PSScriptRoot 'New-WingetManifest.ps1') -Zip $zipFile -Version '0.0.1' `
    -Url "http://localhost:$Port/nanosb-windows-amd64.zip" -OutDir $m -PackageIdentifier $id

  WG validate --manifest $m
  Assert ($wgExit -eq 0) "winget validate failed ($wgExit)"

  $pathBefore = [Environment]::GetEnvironmentVariable('Path', 'User')
  WG install --manifest $m --accept-package-agreements --accept-source-agreements
  Assert ($wgExit -eq 0) "winget install failed ($wgExit)"

  # A new terminal finds each command: winget links it in WinGet\Links
  # (with Developer Mode) or adds the package directory to the user PATH.
  $links = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links'
  function Find-Command([string]$e) {
    $link = Join-Path $links "$e.exe"
    if (Test-Path $link) { return $link }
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
    Assert $cmd "command $e not found in $links or on the PATH"
    $found[$e] = $cmd
    $target = (Get-Item $cmd).Target
    $real = if ($target) { $target } else { $cmd }
    $dir = Split-Path $real
    foreach ($dll in 'krun.dll', 'libkrunfw.dll') {
      if (Test-Path (Join-Path $rel "bin\$dll")) { Assert (Test-Path (Join-Path $dir $dll)) "$dll not next to $real" }
    }
    Write-Host "command ${e}: $cmd"
  }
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
  Write-Host 'WINGET_TEST_OK'
} finally {
  Stop-Job $server -ErrorAction SilentlyContinue; Remove-Job -Force $server -ErrorAction SilentlyContinue
  Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
}
