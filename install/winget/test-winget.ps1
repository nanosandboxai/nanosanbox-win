<#
.SYNOPSIS
  `winget install` from a local manifest, end to end, as the current user.

.DESCRIPTION
  Packs -Bin into a release-layout zip, serves it on http://localhost, writes
  the manifests with New-WingetManifest.ps1, then: winget validate, winget
  install --manifest (user scope), runs every command through winget's
  alias, checks the DLLs sit next to the real executable, winget uninstall,
  and checks the aliases are gone. Prints WINGET_TEST_OK on success.

  Needs local manifests enabled once per machine (admin):
    winget settings --enable LocalManifestFiles
#>
param([Parameter(Mandatory)] [string]$Bin, [int]$Port = 18731)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
function Assert($c, $m) { if (-not $c) { throw "ASSERT: $m" } }
function WG { & winget @args --disable-interactivity; $script:wgExit = $LASTEXITCODE }

$id = 'NanosandboxAI.Nanosandbox.Test'
$work = Join-Path ([IO.Path]::GetTempPath()) "nanosb-winget-$([guid]::NewGuid())"
$rel = Join-Path $work 'release'
New-Item -ItemType Directory -Force (Join-Path $rel 'bin') | Out-Null
Copy-Item (Join-Path $Bin '*') (Join-Path $rel 'bin')
$zip = Join-Path $work 'nanosb-windows-amd64.zip'
Compress-Archive -Path (Join-Path $rel '*') -DestinationPath $zip
$exes = @(Get-ChildItem (Join-Path $rel 'bin') -Filter *.exe | ForEach-Object BaseName)

# Serve the zip (HttpListener on localhost needs no admin).
$server = Start-Job -ArgumentList $zip, $Port -ScriptBlock {
  param($zip, $port)
  $l = New-Object Net.HttpListener
  $l.Prefixes.Add("http://localhost:$port/")
  $l.Start()
  $bytes = [IO.File]::ReadAllBytes($zip)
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
  & (Join-Path $PSScriptRoot 'New-WingetManifest.ps1') -Zip $zip -Version '0.0.1' `
    -Url "http://localhost:$Port/nanosb-windows-amd64.zip" -OutDir $m -PackageIdentifier $id

  WG validate --manifest $m
  Assert ($wgExit -eq 0) "winget validate failed ($wgExit)"

  WG install --manifest $m --scope user --accept-package-agreements --accept-source-agreements --ignore-local-archive-malware-scan
  Assert ($wgExit -eq 0) "winget install failed ($wgExit)"

  # New aliases are on the user PATH (or in the Links dir) for new processes.
  $links = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links'
  foreach ($e in $exes) {
    $alias = Join-Path $links "$e.exe"
    Assert (Test-Path $alias) "alias $alias missing"
    $target = (Get-Item $alias).Target
    if ($target) {
      $dir = Split-Path $target
      foreach ($dll in 'krun.dll', 'libkrunfw.dll') {
        if (Test-Path (Join-Path $rel "bin\$dll")) { Assert (Test-Path (Join-Path $dir $dll)) "$dll not next to $target" }
      }
    }
  }
  if ($exes -contains 'nanosb-win-setup') {
    & (Join-Path $links 'nanosb-win-setup.exe') check --json | Out-Null
    Assert ($LASTEXITCODE -eq 0) "nanosb-win-setup via alias exited $LASTEXITCODE"
  }
  if ($exes -contains 'nanosb') {
    & (Join-Path $links 'nanosb.exe') --version
    Assert ($LASTEXITCODE -eq 0) "nanosb --version via alias exited $LASTEXITCODE"
  }

  WG uninstall --manifest $m --scope user
  Assert ($wgExit -eq 0) "winget uninstall failed ($wgExit)"
  foreach ($e in $exes) { Assert (-not (Test-Path (Join-Path $links "$e.exe"))) "alias $e left behind" }
  Write-Host 'WINGET_TEST_OK'
} finally {
  Stop-Job $server -ErrorAction SilentlyContinue; Remove-Job -Force $server -ErrorAction SilentlyContinue
  Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
}
