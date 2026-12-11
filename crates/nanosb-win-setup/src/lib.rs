//! Windows prerequisite checks (build, x64, HypervisorPlatform, firmware virtualization) for nanosb doctor and the installer.
//!
//! Part of the Windows backend for nanosandbox (see `docs/roadmap.md`).
//! nanosandbox depends on this crate only under `cfg(windows)`.
//! Scaffold (WIN-17): the implementation lands in its epic.

#[cfg(test)]
mod tests {
    #[test]
    fn crate_builds() {
        assert_eq!(env!("CARGO_PKG_NAME"), "nanosb-win-setup");
    }
}
