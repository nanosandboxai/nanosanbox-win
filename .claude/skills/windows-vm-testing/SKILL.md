---
name: windows-vm-testing
description: Use when you need to compile, test or run anything on Windows for nanosandbox or nanosanbox-win — there is no Windows toolchain on the Mac; this drives the Azure Windows 11 test VM (start, sync code without pushing, run cargo, run PowerShell, stop).
---

# Testing on the Azure Windows 11 VM

The only Windows machine is an Azure VM. You drive it from the Mac with
`az vm run-command`. Scripts are in `scripts/vm/` of the `nanosanbox-win` repo
(`/Users/janvaca/devdone-labs/nanosanbox-win/scripts/vm`).

## The machine

| Fact | Value |
|---|---|
| VM | `nanosb-dev-win11-1`, resource group `rg-softbake-nanosandbox-dev`, subscription `Bakeries`, swedencentral |
| OS / size | Windows 11 Pro 25H2 x64, `Standard_D4s_v6` (4 vCPU, nested virtualization) |
| WHP | `HypervisorPlatform` enabled; `WHvCreatePartition` verified working |
| Network | private IP only (no public IP, no RDP from outside); outbound via NAT |
| Toolchain | Rust 1.94.0 at `C:\rust`, VS 2022 Build Tools (MSVC), Git; repo clone at `C:\dev\nanosandbox` |
| Cost | about $0.40/h while running; auto-shutdown 19:00 UTC |

## Workflow

```bash
cd /Users/janvaca/devdone-labs/nanosanbox-win/scripts/vm
./vm-status.sh                 # "VM running" or "VM deallocated"
./vm-up.sh                     # start and wait until it answers
git -C <checkout> add -A       # only committed + STAGED work is synced
./sync-to-vm.sh                # apply the checkout to C:\dev\nanosandbox
./vm-cargo.sh "check -p nanosb-platform" 30
./vm-cargo.sh "test -p nanosb-platform" 40
./vm-down.sh                   # ALWAYS when finished
```

- `vm-cargo.sh "<cargo args>" [tail]` prints `EXIT=<code>` and the last lines.
  The full log stays on the VM at `C:\dev\last.log`.
- `vm-ps.sh file.ps1` runs any PowerShell file. Write the script to a file;
  do not pass PowerShell inline through bash quoting.
- `sync-to-vm.sh` env: `SRC` (local checkout), `BASE` (a commit on the public
  remote), `REMOTE`, `VM_DIR`. Defaults target the nanosandbox seam worktree.
  For this repo: `SRC=/Users/janvaca/devdone-labs/nanosanbox-win VM_DIR='C:\dev\nanosanbox-win' ./sync-to-vm.sh`.

## Rules

1. **One VM command at a time.** `run-command` rejects concurrent calls. Never
   run two helpers in parallel, and never from two agents at once.
2. **Each call costs 30–90 s.** Use `check` before `test`, batch related
   commands, keep tails short.
3. **Deallocate when done** (`vm-down.sh`), also after a failure.
4. **Never push to verify.** The sync script exists so unpushed work can be
   tested. Pushing needs the user's go-ahead.
5. **Never read, print or pass the VM password.** It is in the git-ignored
   `.env`. Nothing here needs it.
6. **Do not upload code through the storage account.** That route is blocked
   by the permission policy.
7. **A run-command call times out after about 90 minutes** and returns only
   the last ~4 KB of output; long jobs must log to a file and be tailed.

## What this setup does not prove

- **Commands run as `NT AUTHORITY\SYSTEM`.** As SYSTEM, `OpenProcess` and
  token reads always succeed, the home directory is the system profile, and
  there is no UAC split. Anything about user identity, integrity levels,
  per-user DACLs or "no admin at run time" is **not verified** by a green run.
  Until issue WIN-1 (run as a normal user through scheduled tasks) is done,
  say so explicitly in every report.
- **No interactive session.** TUI, console control events and clipboard cannot
  be tested through run-command.
- **GitHub `windows-latest` cannot run WHP** (no nested virtualization). VM
  tests are the only source for anything that boots a microVM.

## PowerShell pitfalls seen here

- With `$ErrorActionPreference = 'Stop'`, any native tool writing to stderr
  (rustup, git) aborts the script. Use `'Continue'`, or wrap in
  `cmd /c "... 2>&1"`.
- `%ERRORLEVEL%` inside `cmd /c "a & echo %ERRORLEVEL%"` is expanded too
  early. Use `cmd /v:on` and `!ERRORLEVEL!` (as `vm-cargo.sh` does).
- A test that spawns a detached child under run-command hits a job that
  forbids breakaway; `CREATE_BREAKAWAY_FROM_JOB` fails with access denied.

## Reporting

State the machine context with every Windows result: commit, command,
`EXIT=`, and "ran as SYSTEM" (or as user once WIN-1 exists). Mac results and
Windows results are separate claims; a green Mac run says nothing about
Windows.
