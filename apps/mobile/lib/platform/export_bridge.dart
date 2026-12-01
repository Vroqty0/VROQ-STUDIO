import 'dart:async';

import 'package:flutter/services.dart';

import '../domain/export_plan.dart';

/// A finished export, still in the app's cache until saved or shared.
class ExportedFile {
  const ExportedFile({
    required this.path,
    required this.sizeBytes,
    required this.elapsedMs,
  });

  final String path;
  final int sizeBytes;
  final int elapsedMs;
}

/// Dart side of the "vroq/export" channel (ExportBridge.kt on Android).
///
/// [export] throws [PlatformException] with code `cancelled` when
/// [cancel] stopped it, `busy` when another export runs, `export` (with the
/// Media3 error name as message) when encoding failed, `no_space` and `io`.
abstract class ExportBridge {
  bool get isSupported;

  Future<ExportedFile> export(
    ExportRequest request, {
    void Function(double progress)? onProgress,
  });

  Future<void> cancel();

  /// Lets the user pick where to save a copy (system "Save as" screen).
  /// Returns false when they backed out.
  Future<bool> saveAs(String path, String fileName);

  /// Opens the system share sheet for the file.
  Future<void> share(String path);

  /// Deletes exported files left in the cache.
  Future<void> clearCache();
}

class AndroidExportBridge implements ExportBridge {
  AndroidExportBridge() {
    _channel.setMethodCallHandler(_onNativeCall);
  }

  static const MethodChannel _channel = MethodChannel('vroq/export');
  void Function(double)? _onProgress;

  @override
  bool get isSupported => true;

  Future<void> _onNativeCall(MethodCall call) async {
    if (call.method != 'progress') return;
    final v = (call.arguments as Map<Object?, Object?>?)?['progress'];
    if (v is num) _onProgress?.call(v.toDouble().clamp(0.0, 1.0));
  }

  @override
  Future<ExportedFile> export(
    ExportRequest request, {
    void Function(double progress)? onProgress,
  }) async {
    _onProgress = onProgress;
    try {
      final r = await _channel.invokeMapMethod<Object?, Object?>(
          'export', request.toChannel());
      final path = r?['path'];
      if (path is! String) throw const FormatException('Empty export result');
      final size = r?['sizeBytes'];
      final ms = r?['elapsedMs'];
      return ExportedFile(
        path: path,
        sizeBytes: size is int ? size : 0,
        elapsedMs: ms is int ? ms : 0,
      );
    } finally {
      _onProgress = null;
    }
  }

  @override
  Future<void> cancel() => _channel.invokeMethod<void>('cancel');

  @override
  Future<bool> saveAs(String path, String fileName) async =>
      await _channel.invokeMethod<bool>(
          'saveAs', {'path': path, 'fileName': fileName}) ??
      false;

  @override
  Future<void> share(String path) =>
      _channel.invokeMethod<void>('share', {'path': path});

  @override
  Future<void> clearCache() => _channel.invokeMethod<void>('clearCache');
}

/// Used where no native exporter exists yet (desktop, tests).
class UnsupportedExportBridge implements ExportBridge {
  const UnsupportedExportBridge();

  @override
  bool get isSupported => false;

  Never _no() => throw UnsupportedError('Export is not available here');

  @override
  Future<ExportedFile> export(ExportRequest request,
          {void Function(double progress)? onProgress}) async =>
      _no();

  @override
  Future<void> cancel() async {}

  @override
  Future<bool> saveAs(String path, String fileName) async => _no();

  @override
  Future<void> share(String path) async => _no();

  @override
  Future<void> clearCache() async {}
}
