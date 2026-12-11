#!/usr/bin/env bash
# Run a cargo command on the Windows test VM with the MSVC environment loaded.
# Prints EXIT=<code> then the tail of the output. Runs as SYSTEM.
# Usage: vm-cargo.sh "<cargo args>" [tail-lines]
# Env:   VM_DIR   repo directory on the VM (default C:\dev\nanosandbox)
# One VM command at a time; each call has ~30 s overhead.
set -euo pipefail
. "$(dirname "$0")/_common.sh"
ARGS=$1; TAIL=${2:-40}
VM_DIR=${VM_DIR:-'C:\dev\nanosandbox'}
D=$(mktemp -d)
cat > "$D/cargo.ps1" <<EOF
\$ErrorActionPreference = 'Continue'
\$env:RUSTUP_HOME = 'C:\rust\rustup'; \$env:CARGO_HOME = 'C:\rust\cargo'
\$env:Path = "C:\rust\cargo\bin;C:\Program Files\Git\cmd;" + \$env:Path
\$env:CARGO_TERM_COLOR = 'never'
Set-Location '$VM_DIR'
\$vcvars = 'C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat'
cmd /v:on /c "call \`"\$vcvars\`" >nul && cargo $ARGS > C:\dev\last.log 2>&1 & echo EXIT=!ERRORLEVEL!"
Get-Content C:\dev\last.log -Tail $TAIL
EOF
vm_run_ps "$D/cargo.ps1"
rm -rf "$D"
