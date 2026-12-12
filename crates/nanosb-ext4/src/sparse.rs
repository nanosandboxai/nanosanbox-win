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

/// Allocated byte ranges `(offset, length)` of `file`, in order.
#[cfg(windows)]
fn allocated_ranges(file: &File, len: u64) -> std::io::Result<Vec<(u64, u64)>> {
    use std::os::windows::io::AsRawHandle;
    use windows_sys::Win32::Foundation::ERROR_MORE_DATA;
    use windows_sys::Win32::System::Ioctl::{
        FILE_ALLOCATED_RANGE_BUFFER, FSCTL_QUERY_ALLOCATED_RANGES,
    };
    use windows_sys::Win32::System::IO::DeviceIoControl;

    let mut out = Vec::new();
    let mut start = 0u64;
    let empty = FILE_ALLOCATED_RANGE_BUFFER {
        FileOffset: 0,
        Length: 0,
    };
    let mut buf = vec![empty; 512];
    while start < len {
        let query = FILE_ALLOCATED_RANGE_BUFFER {
            FileOffset: start as i64,
            Length: (len - start) as i64,
        };
        let mut returned = 0u32;
        // SAFETY: valid handle; `query` and `buf` outlive the call and the
        // sizes passed match them.
        let ok = unsafe {
            DeviceIoControl(
                file.as_raw_handle() as _,
                FSCTL_QUERY_ALLOCATED_RANGES,
                (&query as *const FILE_ALLOCATED_RANGE_BUFFER).cast(),
                std::mem::size_of::<FILE_ALLOCATED_RANGE_BUFFER>() as u32,
                buf.as_mut_ptr().cast(),
                (buf.len() * std::mem::size_of::<FILE_ALLOCATED_RANGE_BUFFER>()) as u32,
                &mut returned,
                std::ptr::null_mut(),
            )
        };
        let more = if ok != 0 {
            false
        } else {
            let e = std::io::Error::last_os_error();
            if e.raw_os_error() != Some(ERROR_MORE_DATA as i32) {
                return Err(e);
            }
            true
        };
        let n = returned as usize / std::mem::size_of::<FILE_ALLOCATED_RANGE_BUFFER>();
        for r in &buf[..n] {
            out.push((r.FileOffset as u64, r.Length as u64));
        }
        match (more, out.last()) {
            (true, Some(&(o, l))) => start = o + l,
            _ => break,
        }
    }
    Ok(out)
}

/// The allocated byte ranges `(offset, length)` of the file at `path`
/// (Windows; elsewhere the whole file is one range). Data outside them
/// reads as zeros.
pub fn data_ranges(path: &std::path::Path) -> std::io::Result<Vec<(u64, u64)>> {
    let f = File::open(path)?;
    let len = f.metadata()?.len();
    #[cfg(windows)]
    {
        allocated_ranges(&f, len)
    }
    #[cfg(not(windows))]
    {
        Ok(if len == 0 { Vec::new() } else { vec![(0, len)] })
    }
}

/// Copy a disk image, keeping it sparse: only the source's allocated
/// ranges are read and written (a 16 GiB image with 200 MiB of data copies
/// 200 MiB). Returns the bytes copied.
#[cfg(windows)]
pub fn copy_sparse(src: &std::path::Path, dst: &std::path::Path) -> std::io::Result<u64> {
    use std::io::{Read, Seek, SeekFrom, Write};
    let mut from = File::open(src)?;
    let len = from.metadata()?.len();
    let ranges = allocated_ranges(&from, len)?;
    let mut to = File::create(dst)?;
    mark_sparse(&to);
    to.set_len(len)?;
    let mut copied = 0u64;
    let mut chunk = vec![0u8; 1 << 20];
    for (offset, length) in ranges {
        from.seek(SeekFrom::Start(offset))?;
        to.seek(SeekFrom::Start(offset))?;
        let mut left = length.min(len.saturating_sub(offset));
        while left > 0 {
            let n = left.min(chunk.len() as u64) as usize;
            from.read_exact(&mut chunk[..n])?;
            to.write_all(&chunk[..n])?;
            left -= n as u64;
            copied += n as u64;
        }
    }
    to.sync_all()?;
    Ok(copied)
}

/// Copy a disk image (a plain copy: Unix keeps holes on `set_len` files).
#[cfg(not(windows))]
pub fn copy_sparse(src: &std::path::Path, dst: &std::path::Path) -> std::io::Result<u64> {
    std::fs::copy(src, dst)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn copy_keeps_content_and_size() {
        let dir = std::env::temp_dir().join(format!("ext4-sparse-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let src = dir.join("a.img");
        {
            use std::io::{Seek, SeekFrom, Write};
            let mut f = File::create(&src).unwrap();
            mark_sparse(&f);
            f.set_len(64 << 20).unwrap();
            f.write_all(b"head").unwrap();
            f.seek(SeekFrom::Start(40 << 20)).unwrap();
            f.write_all(b"middle").unwrap();
        }
        let dst = dir.join("b.img");
        let copied = copy_sparse(&src, &dst).unwrap();
        let a = std::fs::read(&src).unwrap();
        let b = std::fs::read(&dst).unwrap();
        assert_eq!(a.len(), 64 << 20);
        assert!(a == b, "copy differs");
        if cfg!(windows) {
            assert!(copied < 8 << 20, "copied {copied} bytes of a sparse file");
            let ranges = data_ranges(&dst).unwrap();
            assert!(
                ranges.iter().map(|r| r.1).sum::<u64>() < 8 << 20,
                "{ranges:?}"
            );
        }
        let _ = std::fs::remove_dir_all(&dir);
    }
}
