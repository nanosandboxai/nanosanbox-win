//! Boot and own one WHP microVM through libkrun 2.0: boot subprocess, console pipes, vsock bridge, pause, stop.
//!
//! Part of the Windows backend for nanosandbox (see `docs/roadmap.md`).
//! nanosandbox depends on this crate only under `cfg(windows)`.
//! Scaffold (WIN-17): the implementation lands in its epic.

#[cfg(test)]
mod tests {
    #[test]
    fn crate_builds() {
        assert_eq!(env!("CARGO_PKG_NAME"), "nanosb-win-vmm");
    }
}
