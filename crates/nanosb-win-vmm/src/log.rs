//! Diagnostics of the boot subprocess. They go to `<run_dir>\vm.log`, never
//! to stdout or stderr: those carry the guest console.

use std::io::Write;
use std::sync::Mutex;

static LOG: Mutex<Option<std::fs::File>> = Mutex::new(None);

pub fn set(f: std::fs::File) {
    *LOG.lock().unwrap_or_else(|e| e.into_inner()) = Some(f);
}

pub fn line(msg: &str) {
    if let Some(f) = LOG.lock().unwrap_or_else(|e| e.into_inner()).as_mut() {
        let _ = writeln!(f, "[nanosb-vm] {msg}");
    }
}
