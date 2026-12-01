//! VROQ STUDIO shared core.
//!
//! Phase 1 surface: version/ABI handshake, frame-accurate time math and
//! streaming SHA-256. Everything is exported through a small, stable C ABI
//! (see `ffi`) consumed from Dart via `dart:ffi`.

pub mod ffi;
pub mod hash;
pub mod timeline;

pub const CORE_VERSION: &str = env!("CARGO_PKG_VERSION");

/// Bumped whenever an exported function signature changes. The Dart side
/// refuses to bind to a library with a different ABI version.
pub const ABI_VERSION: u32 = 1;
