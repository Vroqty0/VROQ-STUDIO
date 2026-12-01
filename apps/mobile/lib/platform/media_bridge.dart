import 'package:flutter/services.dart';
import 'package:project_format/project_format.dart';

/// A file chosen in the system picker (not yet copied).
class PickedMedia {
  const PickedMedia({
    required this.uri,
    required this.name,
    this.sizeBytes,
    this.mimeType,
  });

  final String uri;
  final String name;
  final int? sizeBytes;
  final String? mimeType;

  factory PickedMedia.fromMap(Map<Object?, Object?> m) {
    final size = m['size'];
    return PickedMedia(
      uri: m['uri']! as String,
      name: (m['name'] as String?) ?? 'media',
      sizeBytes: size is int && size >= 0 ? size : null,
      mimeType: m['mime'] as String?,
    );
  }
}

/// What the native probe found in a copied file.
class ProbedMedia {
  const ProbedMedia({
    required this.kind,
    required this.info,
    required this.sizeBytes,
    required this.hasThumbnail,
  });

  final AssetKind kind;
  final MediaInfo info;
  final int sizeBytes;
  final bool hasThumbnail;

  static int? _int(Object? v) => v is int && v >= 0 ? v : null;

  factory ProbedMedia.fromMap(Map<Object?, Object?> m) {
    final kind = switch (m['kind']) {
      'video' => AssetKind.video,
      'audio' => AssetKind.audio,
      'image' => AssetKind.image,
      final k => throw FormatException('Unknown media kind $k'),
    };
    final rot = _int(m['rotation']) ?? 0;
    final fr = m['frameRate'];
    return ProbedMedia(
      kind: kind,
      sizeBytes: _int(m['sizeBytes']) ?? 0,
      hasThumbnail: m['thumb'] == true,
      info: MediaInfo(
        durationUs: _int(m['durationUs']),
        width: _int(m['width']),
        height: _int(m['height']),
        rotation: const {0, 90, 180, 270}.contains(rot) ? rot : 0,
        frameRate: fr is num && fr > 0 && fr <= 1000 ? fr.toDouble() : null,
        videoCodec: m['videoCodec'] as String?,
        audioCodec: m['audioCodec'] as String?,
        sampleRate: _int(m['sampleRate']),
        channels: _int(m['channels']),
        bitrateBps: _int(m['bitrate']),
        mimeType: m['mime'] as String?,
      ),
    );
  }
}

typedef ProgressCallback = void Function(int bytes, int total);

/// Dart side of the "vroq/media" channel (MediaBridge.kt on Android).
/// Abstract so tests and other platforms can supply their own version.
abstract class MediaBridge {
  /// Opens the system picker; an empty list means the user cancelled.
  Future<List<PickedMedia>> pick();

  /// Copies [uri] to [destPath] (via `<dest>.part`), probes it and writes a
  /// thumbnail to [thumbPath]. Throws [PlatformException] with codes:
  /// `no_space`, `unreadable`, `unsupported`, `io`.
  Future<ProbedMedia> importFile({
    required String uri,
    required String destPath,
    required String thumbPath,
    ProgressCallback? onProgress,
  });

  /// Decodes the sound of [path] and writes its peaks to [destPath] (one
  /// byte per 1/50 s, 0..255). Returns the number of peaks; 0 when the file
  /// has no audio. Throws [PlatformException] (`unsupported`, `missing`).
  Future<int> waveform({required String path, required String destPath});

  bool get isSupported;
}

/// Peaks per second in waveform files.
const int waveformPeaksPerSecond = 50;

class AndroidMediaBridge implements MediaBridge {
  AndroidMediaBridge() {
    _channel.setMethodCallHandler(_onNativeCall);
  }

  static const MethodChannel _channel = MethodChannel('vroq/media');
  final Map<String, ProgressCallback> _listeners = {};
  int _nextToken = 0;

  @override
  bool get isSupported => true;

  Future<void> _onNativeCall(MethodCall call) async {
    if (call.method != 'progress') return;
    final args = (call.arguments as Map<Object?, Object?>?) ?? const {};
    final cb = _listeners[args['token']];
    final bytes = args['bytes'];
    final total = args['total'];
    if (cb != null && bytes is int && total is int) cb(bytes, total);
  }

  @override
  Future<List<PickedMedia>> pick() async {
    final raw = await _channel.invokeListMethod<Object?>('pick') ?? const [];
    return raw
        .whereType<Map<Object?, Object?>>()
        .map(PickedMedia.fromMap)
        .toList();
  }

  @override
  Future<ProbedMedia> importFile({
    required String uri,
    required String destPath,
    required String thumbPath,
    ProgressCallback? onProgress,
  }) async {
    final token = 'imp${_nextToken++}';
    if (onProgress != null) _listeners[token] = onProgress;
    try {
      final r = await _channel.invokeMapMethod<Object?, Object?>('import', {
        'uri': uri,
        'dest': destPath,
        'thumb': thumbPath,
        'token': token,
      });
      if (r == null) throw const FormatException('Empty import result');
      return ProbedMedia.fromMap(r);
    } finally {
      _listeners.remove(token);
    }
  }

  @override
  Future<int> waveform({required String path, required String destPath}) async {
    final r = await _channel.invokeMapMethod<Object?, Object?>(
        'waveform', {'path': path, 'dest': destPath});
    final n = r?['count'];
    return n is int ? n : 0;
  }
}

/// Used where no native media layer exists yet (desktop, tests).
class UnsupportedMediaBridge implements MediaBridge {
  const UnsupportedMediaBridge();

  @override
  bool get isSupported => false;

  @override
  Future<List<PickedMedia>> pick() async => const [];

  @override
  Future<ProbedMedia> importFile({
    required String uri,
    required String destPath,
    required String thumbPath,
    ProgressCallback? onProgress,
  }) =>
      throw UnsupportedError('Media import is not available on this platform');

  @override
  Future<int> waveform({required String path, required String destPath}) =>
      throw UnsupportedError('Waveforms are not available on this platform');
}
