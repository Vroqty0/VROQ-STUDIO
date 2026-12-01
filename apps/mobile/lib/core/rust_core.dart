import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

// Native signatures (must match engine/rust_core/src/ffi.rs).
typedef _AbiC = Uint32 Function();
typedef _AbiD = int Function();
typedef _VersionC = Pointer<Utf8> Function();
typedef _VersionD = Pointer<Utf8> Function();
typedef _ConvC = Int64 Function(Int64, Uint32, Uint32);
typedef _ConvD = int Function(int, int, int);
typedef _TimecodeC = Int32 Function(Int64, Uint32, Uint32, Pointer<Uint8>, Size);
typedef _TimecodeD = int Function(int, int, int, Pointer<Uint8>, int);
typedef _Sha256C = Int32 Function(Pointer<Utf8>, Pointer<Uint8>, Size);
typedef _Sha256D = int Function(Pointer<Utf8>, Pointer<Uint8>, int);

/// Thrown when a Rust call returns a non-zero status code.
class RustCoreException implements Exception {
  const RustCoreException(this.function, this.code);
  final String function;
  final int code;

  @override
  String toString() => 'vroq_core.$function failed with code $code';
}

/// Binding to the Rust shared core (libvroq_core).
///
/// If the native library is missing or has an incompatible ABI, [isAvailable]
/// is false and [loadError] explains why. Callers must then show the feature
/// as unavailable — results are never simulated in Dart.
class RustCore {
  RustCore._(this._lib, this.loadError) {
    final lib = _lib;
    if (lib != null) {
      _abi = lib.lookupFunction<_AbiC, _AbiD>('vroq_core_abi_version');
      _version = lib.lookupFunction<_VersionC, _VersionD>('vroq_core_version');
      _usToFrame = lib.lookupFunction<_ConvC, _ConvD>('vroq_us_to_frame');
      _frameToUs = lib.lookupFunction<_ConvC, _ConvD>('vroq_frame_to_us');
      _timecode =
          lib.lookupFunction<_TimecodeC, _TimecodeD>('vroq_format_timecode');
      _sha256 = lib.lookupFunction<_Sha256C, _Sha256D>('vroq_sha256_file');
    }
  }

  /// ABI version this Dart code was written against.
  static const int expectedAbi = 1;

  final DynamicLibrary? _lib;
  final String? loadError;

  late final _AbiD _abi;
  late final _VersionD _version;
  late final _ConvD _usToFrame;
  late final _ConvD _frameToUs;
  late final _TimecodeD _timecode;
  late final _Sha256D _sha256;

  bool get isAvailable => _lib != null;

  static String get _libraryName {
    if (Platform.isWindows) return 'vroq_core.dll';
    if (Platform.isMacOS || Platform.isIOS) return 'libvroq_core.dylib';
    return 'libvroq_core.so'; // Android, Linux
  }

  /// Loads the library once. Never throws.
  static RustCore load() {
    DynamicLibrary lib;
    try {
      final override = Platform.environment['VROQ_CORE_LIB'];
      lib = DynamicLibrary.open(override ?? _libraryName);
    } catch (_) {
      return RustCore._(null, 'library not found ($_libraryName)');
    }
    try {
      final abi = lib.lookupFunction<_AbiC, _AbiD>('vroq_core_abi_version')();
      if (abi != expectedAbi) {
        return RustCore._(null, 'ABI mismatch: core $abi, app $expectedAbi');
      }
      return RustCore._(lib, null);
    } catch (e) {
      return RustCore._(null, 'symbol lookup failed: $e');
    }
  }

  int get abiVersion => _abi();

  String get version => _version().toDartString();

  int usToFrame(int us, int fpsNum, int fpsDen) =>
      _usToFrame(us, fpsNum, fpsDen);

  int frameToUs(int frame, int fpsNum, int fpsDen) =>
      _frameToUs(frame, fpsNum, fpsDen);

  String formatTimecode(int us, int fpsNum, int fpsDen) {
    const len = 32;
    final buf = calloc<Uint8>(len);
    try {
      final rc = _timecode(us, fpsNum, fpsDen, buf, len);
      if (rc != 0) throw RustCoreException('format_timecode', rc);
      return buf.cast<Utf8>().toDartString();
    } finally {
      calloc.free(buf);
    }
  }

  /// Streams the file in Rust (constant memory). Fine on the UI isolate for
  /// small files such as manifests; large media must use a background
  /// isolate (Phase 2).
  String sha256File(String path) {
    const len = 65;
    final out = calloc<Uint8>(len);
    final cPath = path.toNativeUtf8(allocator: calloc);
    try {
      final rc = _sha256(cPath, out, len);
      if (rc != 0) throw RustCoreException('sha256_file', rc);
      return out.cast<Utf8>().toDartString();
    } finally {
      calloc.free(out);
      calloc.free(cPath);
    }
  }
}
