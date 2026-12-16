# Windows dependency builds

Reproducible builds of the native dependencies the Windows backend ships.
Run on Windows 11 x64 as a normal user (no admin). Outputs go to `deps/out/`
(ignored) unless `-OutDir` is given.

## libkrun 2.0 (`krun.dll`, `krun-init`) — `build-libkrun.ps1` (WIN-18)

| Input | Value |
|---|---|
| Source | `https://github.com/containers/libkrun` (default) or the fork `https://github.com/nanosandboxai/libkrun`, commit `f6f5811a91bb44015a4c46b02e529f06e55dc166` (fetched by SHA) |
| Patches | `libkrun-patches/0001…0006` (applied in order; their SHA-256 is written to `BUILDINFO.txt`) |
| Features | `blk,net,ffi` (krun.dll); `timesync` (krun-init) |
| Outputs | `krun.dll`, `krun.dll.lib`, `libkrun.h`; `krun-init`: the patched guest init (static x86_64 musl ELF, no extension), shipped as `bin\krun-init` next to `krun.dll`. `nanosb-win-vmm` boots every guest with it instead of the init embedded by `krun-init-blob`, because patches 0004 (guest exit code with a block-device root) and 0005 (console reopened on the final /dev, so `tty`/ttyname() work) live in it; a missing `krun-init` is a typed spec error, never a silent fallback. |
| Toolchain | Rust 1.100.1 + `x86_64-unknown-linux-musl` target, LLVM 23.1.7 (`C:\llvm`), VS 2022 Build Tools |
| C runtime | static (`-C target-feature=+crt-static`): `krun.dll` must not import `vcruntime140.dll`, which a clean Windows 11 lacks; `check-pe-imports.ps1` checks it here and in `package-deps.ps1` |

Reproducible (`/Brepro`, remapped paths) for a given build environment: the
MSVC linker and Windows SDK versions are part of the input. `krun-init` is
built from a generated workspace root holding `init/common` and
`init/init-binary` (otherwise cargo hashes the absolute path of the `../common`
path dependency into the symbol names), with `-strip-debug` and
`--build-id=none`.

Expected output on the Windows 11 test VM (VS 2022 Build Tools; identical
across build directories and from either source URL, verified 2026-12-11 as
the normal user; `krun-init` identical across two build directories,
verified 2026-12-12 as the normal user). GitHub's `windows-latest` image has a
different MSVC toolset and so gives a different, equally reproducible hash; the release notes record the
hashes of the files actually shipped.

```
4d26daf584a70590b182a25b2708d02b4ce23a863ad043dafdb898710cf8513f  krun.dll
cdd7b73ea38ebdc2e8a1f8d1548af4fd88b2e4b7fad04e6901c3dd3d15cd59fe  krun.dll.lib
1049e598e3e578e21a80c15c0d662988306b6f1aad6b4ea685a71040dad741bb  libkrun.h
0cad2c1b976f1fb2f0ce8e47ec139b1534c1a6773d93ee8cf8136a5b37666ed3  krun-init
```

```bat
powershell -ExecutionPolicy Bypass -File deps\build-libkrun.ps1 -OutDir C:\dev\out\libkrun
```

## libkrunfw (`libkrunfw.dll`, production `-windows` kernel) — `build-libkrunfw.ps1` (WIN-19)

| Input | Value |
|---|---|
| libkrunfw | tag `v6.0.0` (`0197bbc420fdeed30831065ee83bc7450e23db03`), ABI 6 |
| Kernel | `libkrun/linux` branch `libkrunfw-linux-7.3.x` @ `546a7ae2603ff0771c3f0f1cfc88d2c0beebf4fb` (Linux 7.3.6), config `config-libkrunfw-windows_x86_64` |
| Patches | `libkrunfw/patches/0001` — no PE link timestamp (reproducible DLL) |
| Docker overlay | `libkrunfw/enable-docker-netfilter.py` on the config, plus `NETFILTER_XTABLES_LEGACY`, `IP_NF_IPTABLES_LEGACY`, `IP6_NF_IPTABLES_LEGACY` (Linux 6.17+ gates the xtables tables behind them); `check-docker-netfilter-config.py --built` on the resolved `.config`; `write-netfilter-marker.sh` writes `libkrunfw.docker-netfilter` |
| Build host | Alpine v3.25 chroot inside a libkrun (WHP) guest on Windows: `libkrunfw/build-in-guest.sh`, `make OS=Windows` (MinGW) |

No Linux host and no admin: the script boots a throwaway guest with the
runner (`spike/boot` `boot.exe` today, `nanosb-win-vmm` from W6), a sparse
12 GiB scratch disk and gvproxy networking. ~13.5 min on 4 vCPUs.

Expected output (two builds identical, 2026-12-11, Windows 11 VM, normal user):

```
7f14a1bed8f3e53b95735b136db05b9b3b931573a84a09aa593b64e613410857  libkrunfw.dll
083489e75c8948caf19fd0881a0e9b91265d4c48cc7c86ddda63ba7e1896de64  kernel.config
```

Docker build (2026-12-12, Windows 11 VM, normal user, 4 vCPUs):

```
0fc6f5d575334648ca750c1d5f13f5877e935c74eebea8c34aa611d4632edb52  libkrunfw.dll
1b85922db95265b7b3fa3e90ed66229b6fb9d537a928aeba14aa316c704ad30b  libkrunfw.docker-netfilter
b4238bb0ff66e7d58ebb6a5a18e0bd1d7ed20cb82a5015491ddfc84a5b5887e0  kernel.config
```

**Docker in the sandbox.** The kernel carries the same netfilter/bridge/NAT
overlay as nanosandbox's macOS/Linux firmware (the three scripts in
`libkrunfw/` are copied unchanged from nanosandbox `runtime/scripts/ci/`;
keep them in sync). The build fails unless every option ends up built in,
then writes `libkrunfw.docker-netfilter` (content: the kernel version). The
deps zip ships it next to `libkrunfw.dll` in `bin\`; the runtime advertises
`docker_bridge` only when it sits beside the DLL it loads.

**LGPL boundary.** libkrun loads the kernel at run time with
`LoadLibrary("libkrunfw.dll")` (basename, standard DLL search order: the
executable's directory first) and calls `krunfw_get_kernel`. Nothing links
against it: ship it as a separate, replaceable file next to the VMM
executable.

```bat
powershell -ExecutionPolicy Bypass -File deps\build-libkrunfw.ps1 -Runner <boot.exe> -RootImage <alpine rootfs.ext4> -Gvproxy <gvproxy.exe> -OutDir C:\dev\out\libkrunfw
```

## gvproxy (`gvproxy.exe`) — `build-gvproxy.ps1` (WIN-20)

| Input | Value |
|---|---|
| gvisor-tap-vsock | tag `v0.9.1` @ `e161590892af8049457a588201bead5788f604fc` |
| Go | `go1.26.12` windows/amd64 zip from go.dev, SHA-256 `9c7ccefaccc9865cc5493fb02f6eddc053d45acbc6e86f30ab6c400613d7fcf4` (unpacked into the work dir) |
| Patches | `deps/gvproxy-patches/0001…`, applied in name order (SHA-256 of each in `BUILDINFO.txt`) |
| Flags | upstream `gvproxy-windows` target: `-s -w -X …gitVersion=v0.9.1 -H=windowsgui`, plus `-trimpath -buildid=`, `CGO_ENABLED=0` |

Patch `0001` adds an outbound policy for network scopes: `-outbound-allow` and
`-outbound-deny` (CIDR prefixes, repeatable, matched after NAT, deny wins) and
`-no-upstream-dns` (DNS answers only from zones). Without these flags gvproxy
behaves as upstream does.

Expected output: two builds give the same `gvproxy.exe`; its SHA-256 is in
`SHA256SUMS` and the release-deps run log.

```bat
powershell -ExecutionPolicy Bypass -File deps\build-gvproxy.ps1 -OutDir C:\dev\out\gvproxy
```
