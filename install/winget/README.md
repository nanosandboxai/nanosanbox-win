# winget package

`nanosandbox` ships to winget as **`NanosandboxAI.Nanosandbox`**: the release
zip installed as a `zip` installer with nested `portable` commands (per user,
no admin). Every `bin\*.exe` in the zip becomes a command alias
(`nanosb`, `nanosb-win-setup`). The DLLs and `krun-init` stay next to the
executables in the package directory.

- `New-WingetManifest.ps1` writes the three manifests (version, installer,
  defaultLocale) for a given zip, version and download URL. The installer
  SHA-256 comes from the zip itself.
- `test-winget.ps1 -Zip <release zip>` (or `-Bin <dir>`, packed like the
  release) serves the zip on localhost and runs `winget validate`,
  `winget install --manifest`, every command as a new terminal finds it, and
  `winget uninstall`. It prints `WINGET_TEST_OK`. winget links the commands
  in `%LOCALAPPDATA%\Microsoft\WinGet\Links` with Developer Mode, and
  otherwise adds the package directory to the user PATH.
- winget refuses a zip whose entry names use `\` ("Archive malware scan
  detected malware": its zip check rejects them). The release zip is packed
  with `/` (`package.ps1` runs on PowerShell 7); never repack it with Windows
  PowerShell's `Compress-Archive`. Local manifests must be
  enabled once per machine: `winget settings --enable LocalManifestFiles`
  (admin).

## Submission checklist (each release)

1. The release is published on GitHub with `nanosb-windows-amd64.zip`, and
   its executables and DLLs are Authenticode-signed (WIN-65).
2. Generate the manifests from the **published** zip, not a local rebuild,
   so the SHA-256 matches the download:
   ```powershell
   ./New-WingetManifest.ps1 -Zip nanosb-windows-amd64.zip -Version X.Y.Z `
     -Url https://github.com/nanosandboxai/nanosandbox/releases/download/vX.Y.Z/nanosb-windows-amd64.zip `
     -OutDir out
   ```
3. Run `winget validate --manifest out` and get no errors.
4. Test on a clean Windows 11 machine as a normal user:
   `winget install --manifest out`, then `nanosb-win-setup check` and
   `nanosb --version` from a **new** terminal, then
   `winget uninstall --manifest out`.
5. Fork `microsoft/winget-pkgs` and copy `out\*` to
   `manifests/n/NanosandboxAI/Nanosandbox/X.Y.Z/`.
6. Open the PR using the repository's PR template, and tick its checklist
   (one package version per PR; tested with `winget install --manifest`).
7. Watch the validation pipeline: the automated install test, the URL and
   SHA checks, and the SmartScreen/Defender scan. Fix any label it adds
   (`Needs-Author-Feedback`, `Validation-*`) by pushing to the same PR.
8. After merge, check `winget search NanosandboxAI.Nanosandbox` shows the
   new version (the index updates within hours).

The first submission also needs a moderator to approve the new publisher
identifier `NanosandboxAI`. Later versions can be automated with
`wingetcreate update NanosandboxAI.Nanosandbox --urls <zip-url> --version
X.Y.Z --submit`, using a token that only has rights to the fork.
