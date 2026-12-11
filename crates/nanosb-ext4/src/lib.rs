//! Build an ext4 root-disk image in user space from OCI layer tarballs (no mount, no admin) for the Windows backend.
//!
//! Part of the Windows backend for nanosandbox (see `docs/roadmap.md`).
//! nanosandbox depends on this crate only under `cfg(windows)`.
//! Scaffold (WIN-17): the implementation lands in its epic.

#[cfg(test)]
mod tests {
    #[test]
    fn crate_builds() {
        assert_eq!(env!("CARGO_PKG_NAME"), "nanosb-ext4");
    }
}
