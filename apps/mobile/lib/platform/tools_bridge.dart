import 'dart:async';

import 'package:flutter/services.dart';

import '../domain/media_tools.dart';
import 'export_bridge.dart';

/// A file chosen in the system picker (not copied anywhere).
class PickedMedia {
  const PickedMedia({
    required this.uri,
    required this.name,
    this.sizeBytes,
    this.mime,
  });

  final String uri;
  final String name;
  final int? sizeBytes;
  final String? mime;

  static PickedMedia fromMap(Map<Object?, Object?> m) {
    final size = m['size'];
    return PickedMedia(
      uri: m['uri'] as String,
      name: (m['name'] as String?) ?? 'media',
      sizeBytes: size is int && size >= 0 ? size : null,
      mime: m['mime'] as String?,
    );
  }
}

/// One stream inside a media file.
class StreamDetails {
  const StreamDetails({
    required this.type,
    required this.mime,
    this.durationUs,
    this.width,
    this.height,
    this.frameRate,
    this.sampleRate,
    this.channels,
    this.bitrate,
    this.language,
  });

  /// video, audio, text or other.
  final String type;
  final String mime;
  final int? durationUs;
  final int? width;
  final int? height;
  final double? frameRate;
  final int? sampleRate;
  final int? channels;
  final int? bitrate;
  final String? language;

  static StreamDetails fromMap(Map<Object?, Object?> m) => StreamDetails(
        type: (m['type'] as String?) ?? 'other',
        mime: (m['mime'] as String?) ?? '?',
        durationUs: _int(m['durationUs']),
        width: _int(m['width']),
        height: _int(m['height']),
        frameRate: (m['frameRate'] as num?)?.toDouble(),
        sampleRate: _int(m['sampleRate']),
        channels: _int(m['channels']),
        bitrate: _int(m['bitrate']),
        language: m['language'] as String?,
      );
}

/// What the metadata viewer shows for one file.
class MediaDetails {
  const MediaDetails({
    required this.kind,
    required this.name,
    this.sizeBytes,
    this.mime,
    this.container,
    this.durationUs,
    this.width,
    this.height,
    this.rotation = 0,
    this.bitrate,
    this.tags = const {},
    this.streams = const [],
  });

  /// video, audio or image.
  final String kind;
  final String name;
  final int? sizeBytes;
  final String? mime;
  final String? container;
  final int? durationUs;

  /// Stored size; [displayWidth]/[displayHeight] apply the rotation.
  final int? width;
  final int? height;
  final int rotation;
  final int? bitrate;
  final Map<String, String> tags;
  final List<StreamDetails> streams;

  bool get _swapped => rotation == 90 || rotation == 270;
  int? get displayWidth => _swapped ? height : width;
  int? get displayHeight => _swapped ? width : height;

  /// Frame rate of the first video stream, if reported.
  double? get frameRate {
    for (final s in streams) {
      if (s.type == 'video' && s.frameRate != null) return s.frameRate;
    }
    return null;
  }

  bool get hasAudio =>
      kind == 'audio' || streams.any((s) => s.type == 'audio');

  static MediaDetails fromMap(Map<Object?, Object?> m) {
    final tags = <String, String>{};
    final rawTags = m['tags'];
    if (rawTags is Map) {
      rawTags.forEach((k, v) {
        if (k is String && v is String) tags[k] = v;
      });
    }
    final streams = <StreamDetails>[];
    final rawStreams = m['streams'];
    if (rawStreams is List) {
      for (final s in rawStreams) {
        if (s is Map<Object?, Object?>) streams.add(StreamDetails.fromMap(s));
      }
    }
    final size = _int(m['size']);
    return MediaDetails(
      kind: (m['kind'] as String?) ?? 'video',
      name: (m['name'] as String?) ?? 'media',
      sizeBytes: size != null && size >= 0 ? size : null,
      mime: m['mime'] as String?,
      container: (m['container'] ?? m['format']) as String?,
      durationUs: _int(m['durationUs']),
      width: _int(m['width']),
      height: _int(m['height']),
      rotation: _int(m['rotation']) ?? 0,
      bitrate: _int(m['bitrate']),
      tags: tags,
      streams: streams,
    );
  }
}

int? _int(Object? v) => v is int ? v : (v is num ? v.toInt() : null);

/// Dart side of the "vroq/tools" channel (ToolsBridge.kt on Android).
///
/// [run] throws [PlatformException] with code `cancelled`, `busy`,
/// `no_space`, `unsupported`, `mixed` (merge of video and audio files),
/// `export` (Media3 error name as message) or `io`.
abstract class ToolsBridge {
  bool get isSupported;

  /// Opens the system picker; an empty list when the user backed out.
  Future<List<PickedMedia>> pick(List<String> mimes, {bool multiple = false});

  Future<MediaDetails> info(String uri);

  Future<ExportedFile> run(
    ToolRequest request, {
    void Function(double progress)? onProgress,
  });

  Future<void> cancel();
  Future<bool> saveAs(String path, String fileName);
  Future<void> share(String path);
  Future<void> clearCache();
}

class AndroidToolsBridge implements ToolsBridge {
  AndroidToolsBridge() {
    _channel.setMethodCallHandler(_onNativeCall);
  }

  static const MethodChannel _channel = MethodChannel('vroq/tools');
  void Function(double)? _onProgress;

  @override
  bool get isSupported => true;

  Future<void> _onNativeCall(MethodCall call) async {
    if (call.method != 'progress') return;
    final v = (call.arguments as Map<Object?, Object?>?)?['progress'];
    if (v is num) _onProgress?.call(v.toDouble().clamp(0.0, 1.0));
  }

  @override
  Future<List<PickedMedia>> pick(List<String> mimes,
      {bool multiple = false}) async {
    final r = await _channel.invokeListMethod<Object?>(
        'pick', {'mimes': mimes, 'multiple': multiple});
    return [
      for (final e in r ?? const <Object?>[])
        if (e is Map<Object?, Object?>) PickedMedia.fromMap(e),
    ];
  }

  @override
  Future<MediaDetails> info(String uri) async {
    final r =
        await _channel.invokeMapMethod<Object?, Object?>('info', {'uri': uri});
    if (r == null) throw const FormatException('No media details');
    return MediaDetails.fromMap(r);
  }

  @override
  Future<ExportedFile> run(
    ToolRequest request, {
    void Function(double progress)? onProgress,
  }) async {
    _onProgress = onProgress;
    try {
      final r = await _channel.invokeMapMethod<Object?, Object?>(
          'run', request.toChannel());
      final path = r?['path'];
      if (path is! String) throw const FormatException('Empty tool result');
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

/// Used where the native tools do not exist (desktop, tests).
class UnsupportedToolsBridge implements ToolsBridge {
  const UnsupportedToolsBridge();

  @override
  bool get isSupported => false;

  Never _no() => throw UnsupportedError('Media tools are not available here');

  @override
  Future<List<PickedMedia>> pick(List<String> mimes,
          {bool multiple = false}) async =>
      _no();

  @override
  Future<MediaDetails> info(String uri) async => _no();

  @override
  Future<ExportedFile> run(ToolRequest request,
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
