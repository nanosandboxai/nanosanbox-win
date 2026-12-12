//! Keep unwritten image blocks sparse on the host file system.
//!
//! On Unix-like hosts a file extended with `set_len` is sparse already. NTFS
//! only leaves unwritten ranges unallocated if the file carries the sparse
//! attribute, so on Windows we set it (best effort: on file systems without
//! sparse support the image is still correct, just fully allocated).

use std::fs::File;

#[cfg(windows)]
pub fn mark_sparse(file: &File) {
    use std::os::windows::io::AsRawHandle;
    use windows_sys::Win32::System::Ioctl::FSCTL_SET_SPARSE;
    use windows_sys::Win32::System::IO::DeviceIoControl;

    let mut returned: u32 = 0;
    // SAFETY: the handle is a valid open file handle owned by `file` for the
    // duration of the call; no input/output buffers are passed (a null input
    // buffer means "set sparse").
    unsafe {
        DeviceIoControl(
            file.as_raw_handle() as _,
            FSCTL_SET_SPARSE,
            std::ptr::null(),
            0,
            std::ptr::null_mut(),
            0,
            &mut returned,
            std::ptr::null_mut(),
        );
    }
}

#[cfg(not(windows))]
pub fn mark_sparse(_file: &File) {}
