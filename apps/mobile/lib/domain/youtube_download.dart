/// Pure-Dart model of the YouTube download screen: link parsing and the
/// formats the native side ("vroq/youtube", YoutubeBridge.kt) offers.
library;

final RegExp _videoId = RegExp(r'^[A-Za-z0-9_-]{11}$');

const Set<String> _hosts = {
  'youtube.com',
  'www.youtube.com',
  'm.youtube.com',
  'music.youtube.com',
  'youtube-nocookie.com',
  'www.youtube-nocookie.com',
};

/// The 11-character video id in a YouTube link, or null when [input] is not
/// a link to one video. Accepts watch, youtu.be, shorts, live, embed and
/// music links, with or without a scheme, and text around the link (as
/// shared from the YouTube app).
String? youtubeVideoId(String input) {
  final match =
      RegExp(r'(?:https?://)?[^\s/]*(?:youtube(?:-nocookie)?\.com|youtu\.be)/\S*',
              caseSensitive: false)
          .firstMatch(input.trim());
  if (match == null) return null;
  var text = match.group(0)!;
  if (!text.toLowerCase().startsWith('http')) text = 'https://$text';
  final Uri uri;
  try {
    uri = Uri.parse(text);
  } on FormatException {
    return null;
  }
  final host = uri.host.toLowerCase();
  final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();

  String? id;
  if (host == 'youtu.be' || host == 'www.youtu.be') {
    id = segments.isNotEmpty ? segments.first : null;
  } else if (_hosts.contains(host)) {
    if (segments.isNotEmpty && segments.first == 'watch') {
      id = uri.queryParameters['v'];
    } else if (segments.length >= 2 &&
        const {'shorts', 'live', 'embed', 'v'}.contains(segments.first)) {
      id = segments[1];
    } else if (segments.isEmpty || segments.first == 'watch') {
      id = uri.queryParameters['v'];
    }
  }
  if (id == null || !_videoId.hasMatch(id)) return null;
  return id;
}

/// A canonical watch link for [input], or null (see [youtubeVideoId]).
String? normalizeYoutubeUrl(String input) {
  final id = youtubeVideoId(input);
  return id == null ? null : 'https://www.youtube.com/watch?v=$id';
}

/// File name (without extension) for a video title: unsafe characters
/// replaced, at most 60 characters.
String youtubeBaseName(String title, {String fallback = 'YouTube'}) {
  var n = title
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  while (n.startsWith('.')) {
    n = n.substring(1);
  }
  if (n.length > 60) {
    // Do not cut an emoji in half.
    final half = (n.codeUnitAt(59) & 0xFC00) == 0xD800;
    n = n.substring(0, half ? 59 : 60).trim();
  }
  return n.isEmpty ? fallback : n;
}

enum YoutubeKind { video, audio }

/// One file the native side can write without re-encoding.
class YoutubeFormat {
  const YoutubeFormat({
    required this.id,
    required this.kind,
    this.height = 0,
    this.fps = 0,
    this.bitrate = 0,
    this.sizeBytes,
    this.url,
  });

  final String id;
  final YoutubeKind kind;

  /// Video height in pixels (0 for audio).
  final int height;
  final int fps;

  /// Bits per second (0 when unknown).
  final int bitrate;

  /// Exact or estimated size; null when unknown.
  final int? sizeBytes;

  /// Direct address of a finished MP4 (Instagram); null for YouTube, where
  /// the native side keeps the streams of the last resolved video.
  final String? url;

  /// "1080p60", "720p", or "128 kb/s" for audio.
  String get label {
    if (kind == YoutubeKind.audio) {
      return bitrate > 0 ? '${(bitrate / 1000).round()} kb/s' : 'M4A';
    }
    if (height <= 0) return 'MP4';
    return fps > 30 ? '${height}p$fps' : '${height}p';
  }

  String get extension => kind == YoutubeKind.audio ? 'm4a' : 'mp4';

  static YoutubeFormat fromMap(Map<Object?, Object?> m) {
    final size = _int(m['sizeBytes']);
    return YoutubeFormat(
      id: m['id'] as String,
      kind: m['kind'] == 'audio' ? YoutubeKind.audio : YoutubeKind.video,
      height: _int(m['height']) ?? 0,
      fps: _int(m['fps']) ?? 0,
      bitrate: _int(m['bitrate']) ?? 0,
      sizeBytes: size != null && size > 0 ? size : null,
    );
  }
}

/// What the screen shows after a link (YouTube or Instagram) is resolved.
class YoutubeVideo {
  const YoutubeVideo({
    required this.title,
    required this.formats,
    this.uploader,
    this.durationS = 0,
    this.thumbnail,
  });

  final String title;
  final String? uploader;
  final int durationS;
  final String? thumbnail;
  final List<YoutubeFormat> formats;

  /// Video formats, highest first.
  List<YoutubeFormat> get videoFormats {
    final v = formats.where((f) => f.kind == YoutubeKind.video).toList()
      ..sort((a, b) {
        final h = b.height.compareTo(a.height);
        return h != 0 ? h : b.fps.compareTo(a.fps);
      });
    return v;
  }

  YoutubeFormat? get audioFormat {
    YoutubeFormat? best;
    for (final f in formats) {
      if (f.kind == YoutubeKind.audio &&
          (best == null || f.bitrate > best.bitrate)) {
        best = f;
      }
    }
    return best;
  }

  /// The preselected video format: the highest at or below [maxHeight]
  /// (1080p keeps files reasonable on a phone), else the lowest offered.
  YoutubeFormat? defaultVideo({int maxHeight = 1080}) {
    final v = videoFormats;
    if (v.isEmpty) return null;
    for (final f in v) {
      if (f.height <= maxHeight) return f;
    }
    return v.last;
  }

  static YoutubeVideo fromMap(Map<Object?, Object?> m) {
    final formats = <YoutubeFormat>[];
    final raw = m['formats'];
    if (raw is List) {
      for (final f in raw) {
        if (f is Map<Object?, Object?> && f['id'] is String) {
          formats.add(YoutubeFormat.fromMap(f));
        }
      }
    }
    final title = (m['title'] as String?)?.trim();
    final uploader = (m['uploader'] as String?)?.trim();
    return YoutubeVideo(
      title: title == null || title.isEmpty ? 'YouTube' : title,
      uploader: uploader == null || uploader.isEmpty ? null : uploader,
      durationS: _int(m['durationS']) ?? 0,
      thumbnail: m['thumbnail'] as String?,
      formats: formats,
    );
  }
}

int? _int(Object? v) => v is int ? v : (v is num ? v.toInt() : null);
