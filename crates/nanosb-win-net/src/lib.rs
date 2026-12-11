//! gvproxy.exe sidecar for nanosandbox on Windows: lifecycle, stream link to the VM, port-forward API.
//!
//! Part of the Windows backend for nanosandbox (see `docs/roadmap.md`).
//! nanosandbox depends on this crate only under `cfg(windows)`.
//! Scaffold (WIN-17): the implementation lands in its epic.

#[cfg(test)]
mod tests {
    #[test]
    fn crate_builds() {
        assert_eq!(env!("CARGO_PKG_NAME"), "nanosb-win-net");
    }
}
