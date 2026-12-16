import 'dart:async';

import 'package:flutter/services.dart';

import '../domain/instagram_download.dart';
import '../domain/youtube_download.dart';
import 'export_bridge.dart';

/// Where a download landed in the phone's media library.
class GallerySave {
  const GallerySave({required this.uri, required this.folder, required this.mime});

  /// content:// URI of the gallery item (for "Open").
  final String uri;

  /// e.g. `Movies/VROQ` or `Music/VROQ`.
  final String folder;
  final String mime;
}

/// Dart side of the "vroq/youtube" channel (YoutubeBridge.kt on Android).
///
/// Errors are [PlatformException]s with code `live`, `no_stream`, `age`,
/// `private`, `region`, `paid`, `unavailable`, `blocked`, `extract`,
/// `network`, `expired`, `unsupported` (no sound in the video),
/// `no_space`, `busy`, `cancelled`, `export`
/// (mux failure), `gallery`, `permission`, `no_app` or `io`.
abstract class YoutubeBridge {
  bool get isSupported;

  Future<YoutubeVideo> resolve(String url);

  /// Opens a public Instagram page off screen and returns its data.
  Future<InstagramPage> readInstagramPage(String url);

  /// Downloads [format] into the app cache: a stream of the last resolved
  /// YouTube video, or the direct address an Instagram format carries.
  Future<ExportedFile> download(
    YoutubeFormat format, {
    required String baseName,
    void Function(double progress)? onProgress,
  });

  Future<void> cancel();
  Future<GallerySave> saveToGallery(String path);
  Future<void> share(String path);
  Future<void> open(String uri, String mime);
}

class AndroidYoutubeBridge implements YoutubeBridge {
  AndroidYoutubeBridge() {
    _channel.setMethodCallHandler(_onNativeCall);
  }

  static const MethodChannel _channel = MethodChannel('vroq/youtube');
  void Function(double)? _onProgress;

  @override
  bool get isSupported => true;

  Future<void> _onNativeCall(MethodCall call) async {
    if (call.method != 'progress') return;
    final v = (call.arguments as Map<Object?, Object?>?)?['progress'];
    if (v is num) _onProgress?.call(v.toDouble().clamp(0.0, 1.0));
  }

  @override
  Future<YoutubeVideo> resolve(String url) async {
    final r = await _channel
        .invokeMapMethod<Object?, Object?>('resolve', {'url': url});
    if (r == null) throw const FormatException('Empty answer');
    return YoutubeVideo.fromMap(r);
  }

  @override
  Future<InstagramPage> readInstagramPage(String url) async {
    final r = await _channel
        .invokeMapMethod<Object?, Object?>('readInstagramPage', {'url': url});
    if (r == null) throw const FormatException('Empty answer');
    return InstagramPage.fromMap(r);
  }

  @override
  Future<ExportedFile> download(
    YoutubeFormat format, {
    required String baseName,
    void Function(double progress)? onProgress,
  }) async {
    _onProgress = onProgress;
    try {
      final r = await _channel.invokeMapMethod<Object?, Object?>(
          'download', {
        'formatId': format.id,
        'baseName': baseName,
        if (format.url != null) ...{
          'url': format.url,
          'kind': format.kind.name,
          'height': format.height,
        },
      });
      final path = r?['path'];
      if (path is! String) throw const FormatException('Empty download');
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
  Future<GallerySave> saveToGallery(String path) async {
    final r = await _channel
        .invokeMapMethod<Object?, Object?>('saveToGallery', {'path': path});
    final uri = r?['uri'];
    if (uri is! String) throw const FormatException('Not saved');
    return GallerySave(
      uri: uri,
      folder: (r?['folder'] as String?) ?? '',
      mime: (r?['mime'] as String?) ?? 'video/mp4',
    );
  }

  @override
  Future<void> share(String path) =>
      _channel.invokeMethod<void>('share', {'path': path});

  @override
  Future<void> open(String uri, String mime) =>
      _channel.invokeMethod<void>('open', {'uri': uri, 'mime': mime});
}

/// Used where the native side does not exist (desktop, tests).
class UnsupportedYoutubeBridge implements YoutubeBridge {
  const UnsupportedYoutubeBridge();

  @override
  bool get isSupported => false;

  Never _no() => throw UnsupportedError('Video download is not available here');

  @override
  Future<YoutubeVideo> resolve(String url) async => _no();

  @override
  Future<InstagramPage> readInstagramPage(String url) async => _no();

  @override
  Future<ExportedFile> download(YoutubeFormat format,
          {required String baseName,
          void Function(double progress)? onProgress}) async =>
      _no();

  @override
  Future<void> cancel() async {}

  @override
  Future<GallerySave> saveToGallery(String path) async => _no();

  @override
  Future<void> share(String path) async => _no();

  @override
  Future<void> open(String uri, String mime) async => _no();
}
