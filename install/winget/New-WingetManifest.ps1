<#
.SYNOPSIS
  Generate the winget manifests (multi-file, schema 1.10.0) for a nanosandbox
  release zip.

.DESCRIPTION
  The package is the release zip installed as a winget "zip" installer with
  nested "portable" commands (portable installs are per user, no admin). Every *.exe under
  the zip's bin\ becomes a command alias; the DLLs and krun-init stay next to
  them in the package directory. The installer SHA-256 is computed from the
  zip, so the manifest always matches the file at -Url.

.EXAMPLE
  ./New-WingetManifest.ps1 -Zip nanosb-windows-amd64.zip -Version 0.9.0 `
    -Url https://github.com/nanosandboxai/nanosandbox/releases/download/v0.9.0/nanosb-windows-amd64.zip `
    -OutDir manifests
#>
param(
  [Parameter(Mandatory)] [string]$Zip,
  [Parameter(Mandatory)] [string]$Version,
  [Parameter(Mandatory)] [string]$Url,
  [Parameter(Mandatory)] [string]$OutDir,
  [string]$PackageIdentifier = 'NanosandboxAI.Nanosandbox'
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$Zip = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Zip)
$OutDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutDir)

Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive = [IO.Compression.ZipFile]::OpenRead($Zip)
try {
  $exes = @($archive.Entries | ForEach-Object { $_.FullName -replace '/', '\' } |
    Where-Object { $_ -match '^bin\\[^\\]+\.exe$' } | Sort-Object)
} finally { $archive.Dispose() }
if (-not $exes) { throw "no bin\*.exe in $Zip" }
$sha = (Get-FileHash -Algorithm SHA256 $Zip).Hash.ToUpper()

$schema = '1.10.0'
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
function Write-Manifest($name, $kind, [string[]]$body) {
  $lines = @(
    "# yaml-language-server: `$schema=https://aka.ms/winget-manifest.$kind.$schema.schema.json"
    "PackageIdentifier: $PackageIdentifier"
    "PackageVersion: $Version"
  ) + $body + @("ManifestType: $kind", "ManifestVersion: $schema")
  [IO.File]::WriteAllLines((Join-Path $OutDir $name), $lines, (New-Object Text.UTF8Encoding $false))
}

Write-Manifest "$PackageIdentifier.yaml" 'version' @('DefaultLocale: en-US')

$nested = foreach ($e in $exes) {
  $alias = [IO.Path]::GetFileNameWithoutExtension($e)
  "  - RelativeFilePath: $e"
  "    PortableCommandAlias: $alias"
}
Write-Manifest "$PackageIdentifier.installer.yaml" 'installer' (@(
  'InstallerType: zip'
  'NestedInstallerType: portable'
  'NestedInstallerFiles:'
) + $nested + @(
  'MinimumOSVersion: 10.0.22000.0'
  'Installers:'
  '  - Architecture: x64'
  "    InstallerUrl: $Url"
  "    InstallerSha256: $sha"
))

Write-Manifest "$PackageIdentifier.locale.en-US.yaml" 'defaultLocale' @(
  'PackageLocale: en-US'
  'Publisher: nanosandbox'
  'PublisherUrl: https://github.com/nanosandboxai'
  'PackageName: nanosandbox'
  'PackageUrl: https://github.com/nanosandboxai/nanosandbox'
  'License: Apache-2.0'
  'LicenseUrl: https://github.com/nanosandboxai/nanosandbox/blob/main/LICENSE'
  'ShortDescription: Run AI coding agents in isolated microVM sandboxes.'
  'Description: nanosandbox runs each sandbox as a lightweight virtual machine (Windows Hypervisor Platform on Windows). Requires the Windows Hypervisor Platform feature; run nanosb-win-setup check to verify the machine.'
  'Tags:'
  '  - sandbox'
  '  - microvm'
  '  - ai-agents'
)
Write-Host "wrote 3 manifests to $OutDir ($($exes.Count) command(s), sha256 $sha)"
