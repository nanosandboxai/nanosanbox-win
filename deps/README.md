# Windows dependency builds

Reproducible builds of the native dependencies the Windows backend ships.
Run on Windows 11 x64 as a normal user (no admin). Outputs go to `deps/out/`
(ignored) unless `-OutDir` is given.

## libkrun 2.0 (`krun.dll`) — `build-libkrun.ps1` (WIN-18)

| Input | Value |
|---|---|
| Source | `https://github.com/containers/libkrun` (default) or the fork `https://github.com/nanosandboxai/libkrun`, commit `f6f5811a91bb44015a4c46b02e529f06e55dc166` (fetched by SHA) |
| Patches | `libkrun-patches/0001…0003` (applied in order; their SHA-256 is written to `BUILDINFO.txt`) |
| Features | `blk,net,ffi` |
| Toolchain | Rust 1.100.1 + `x86_64-unknown-linux-musl` target, LLVM 23.1.7 (`C:\llvm`), VS 2022 Build Tools |

Reproducible (`/Brepro`, remapped paths). Expected output, identical across
builds in different directories and from either source URL (verified
2026-12-11 on the Windows 11 test VM as the normal user):

```
4d26daf584a70590b182a25b2708d02b4ce23a863ad043dafdb898710cf8513f  krun.dll
cdd7b73ea38ebdc2e8a1f8d1548af4fd88b2e4b7fad04e6901c3dd3d15cd59fe  krun.dll.lib
1049e598e3e578e21a80c15c0d662988306b6f1aad6b4ea685a71040dad741bb  libkrun.h
```

```bat
powershell -ExecutionPolicy Bypass -File deps\build-libkrun.ps1 -OutDir C:\dev\out\libkrun
```
