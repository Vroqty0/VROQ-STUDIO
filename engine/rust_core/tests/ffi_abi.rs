//! Exercises the exported C ABI exactly as Dart calls it.

use std::ffi::{CStr, CString};
use std::io::Write;

use vroq_core::ffi::*;

#[test]
fn version_handshake() {
    assert_eq!(vroq_core_abi_version(), vroq_core::ABI_VERSION);
    let v = unsafe { CStr::from_ptr(vroq_core_version()) };
    assert_eq!(v.to_str().unwrap(), vroq_core::CORE_VERSION);
}

#[test]
fn timecode_into_buffer() {
    let mut buf = [0u8; 32];
    let rc = unsafe { vroq_format_timecode(61_500_000, 30, 1, buf.as_mut_ptr(), buf.len()) };
    assert_eq!(rc, OK);
    let s = CStr::from_bytes_until_nul(&buf).unwrap().to_str().unwrap();
    assert_eq!(s, "00:01:01:15");

    let mut tiny = [0u8; 4];
    assert_eq!(
        unsafe { vroq_format_timecode(0, 30, 1, tiny.as_mut_ptr(), tiny.len()) },
        ERR_BUFFER_TOO_SMALL
    );
    assert_eq!(
        unsafe { vroq_format_timecode(0, 0, 1, buf.as_mut_ptr(), buf.len()) },
        ERR_INVALID_ARG
    );
}

#[test]
fn frame_conversion() {
    assert_eq!(vroq_us_to_frame(2_000_000, 60, 1), 120);
    assert_eq!(vroq_frame_to_us(120, 60, 1), 2_000_000);
    assert_eq!(vroq_us_to_frame(1, 0, 1), i64::MIN);
}

#[test]
fn sha256_of_file() {
    let dir = std::env::temp_dir().join(format!("vroq_ffi_{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let file = dir.join("abc.txt");
    std::fs::File::create(&file)
        .unwrap()
        .write_all(b"abc")
        .unwrap();

    let path = CString::new(file.to_str().unwrap()).unwrap();
    let mut out = [0u8; 65];
    assert_eq!(
        unsafe { vroq_sha256_file(path.as_ptr(), out.as_mut_ptr(), out.len()) },
        OK
    );
    let hex = CStr::from_bytes_until_nul(&out).unwrap().to_str().unwrap();
    assert_eq!(
        hex,
        "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    );

    let missing = CString::new(dir.join("nope").to_str().unwrap()).unwrap();
    assert_eq!(
        unsafe { vroq_sha256_file(missing.as_ptr(), out.as_mut_ptr(), out.len()) },
        ERR_IO
    );
    std::fs::remove_dir_all(&dir).unwrap();
}
