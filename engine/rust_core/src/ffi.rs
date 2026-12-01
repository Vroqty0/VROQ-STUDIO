//! C ABI exported to Dart (`dart:ffi`).
//!
//! Conventions:
//! - Return codes: 0 = OK, negative = error (see `ERR_*`).
//! - Strings are written into caller-provided buffers (no cross-allocator
//!   frees), always NUL-terminated when the call succeeds.
//! - No function panics across the boundary (release profile aborts on panic,
//!   and inputs are validated before use).

use std::ffi::{c_char, CStr};
use std::path::Path;

use crate::hash;
use crate::timeline::{self, FrameRate};

pub const OK: i32 = 0;
pub const ERR_NULL: i32 = -1;
pub const ERR_INVALID_ARG: i32 = -2;
pub const ERR_BUFFER_TOO_SMALL: i32 = -3;
pub const ERR_IO: i32 = -4;
pub const ERR_UTF8: i32 = -5;

static VERSION_CSTR: &[u8] = concat!(env!("CARGO_PKG_VERSION"), "\0").as_bytes();

fn write_str(s: &str, out: *mut u8, out_len: usize) -> i32 {
    if out.is_null() {
        return ERR_NULL;
    }
    let bytes = s.as_bytes();
    if bytes.len() + 1 > out_len {
        return ERR_BUFFER_TOO_SMALL;
    }
    // SAFETY: caller guarantees `out` points to `out_len` writable bytes.
    unsafe {
        std::ptr::copy_nonoverlapping(bytes.as_ptr(), out, bytes.len());
        *out.add(bytes.len()) = 0;
    }
    OK
}

#[no_mangle]
pub extern "C" fn vroq_core_abi_version() -> u32 {
    crate::ABI_VERSION
}

/// Static NUL-terminated version string. Must not be freed.
#[no_mangle]
pub extern "C" fn vroq_core_version() -> *const c_char {
    VERSION_CSTR.as_ptr() as *const c_char
}

#[no_mangle]
pub extern "C" fn vroq_us_to_frame(us: i64, fps_num: u32, fps_den: u32) -> i64 {
    match FrameRate::new(fps_num, fps_den) {
        Some(fr) => timeline::us_to_frame(us, fr),
        None => i64::MIN,
    }
}

#[no_mangle]
pub extern "C" fn vroq_frame_to_us(frame: i64, fps_num: u32, fps_den: u32) -> i64 {
    match FrameRate::new(fps_num, fps_den) {
        Some(fr) => timeline::frame_to_us(frame, fr),
        None => i64::MIN,
    }
}

/// # Safety
/// `out` must point to `out_len` writable bytes.
#[no_mangle]
pub unsafe extern "C" fn vroq_format_timecode(
    us: i64,
    fps_num: u32,
    fps_den: u32,
    out: *mut u8,
    out_len: usize,
) -> i32 {
    let Some(fr) = FrameRate::new(fps_num, fps_den) else {
        return ERR_INVALID_ARG;
    };
    write_str(&timeline::format_timecode(us, fr), out, out_len)
}

/// # Safety
/// `path` must be a valid NUL-terminated string and `out` must point to
/// `out_len` writable bytes.
///
/// Streams the file at `path` (UTF-8, NUL-terminated) and writes the lowercase
/// hex SHA-256 (64 chars + NUL) into `out` (needs >= 65 bytes).
#[no_mangle]
pub unsafe extern "C" fn vroq_sha256_file(
    path: *const c_char,
    out: *mut u8,
    out_len: usize,
) -> i32 {
    if path.is_null() {
        return ERR_NULL;
    }
    // SAFETY: caller passes a valid NUL-terminated string.
    let p = match unsafe { CStr::from_ptr(path) }.to_str() {
        Ok(s) => s,
        Err(_) => return ERR_UTF8,
    };
    if out_len < 65 {
        return ERR_BUFFER_TOO_SMALL;
    }
    match hash::sha256_file(Path::new(p)) {
        Ok(d) => write_str(&hash::to_hex(&d), out, out_len),
        Err(_) => ERR_IO,
    }
}
