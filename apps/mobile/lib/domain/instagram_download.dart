/// Pure-Dart side of Instagram downloads: link parsing, and reading the
/// media out of a public post page that the native side opened in a WebView
/// (InstagramPageReader.kt). Only what Instagram shows without an account
/// is read; private posts and stories are out of reach on purpose.
library;

import 'dart:convert';

import 'youtube_download.dart';

const Set<String> _hosts = {
  'instagram.com',
  'www.instagram.com',
  'm.instagram.com',
  'instagr.am',
  'www.instagr.am',
};

const Set<String> _postKinds = {'p', 'reel', 'reels', 'tv'};

const String _alphabet =
    'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';

final RegExp _code = RegExp(r'^[A-Za-z0-9_-]{5,}$');

Uri? _instagramUri(String input) {
  final match = RegExp(
          r'(?:https?://)?(?:[a-z]+\.)?(?:instagram\.com|instagr\.am)/\S*',
          caseSensitive: false)
      .firstMatch(input.trim());
  if (match == null) return null;
  // "evil-instagram.com/…" must not pass as "instagram.com/…".
  if (match.start > 0 &&
      RegExp(r'[A-Za-z0-9._/@-]').hasMatch(input.trim()[match.start - 1])) {
    return null;
  }
  var text = match.group(0)!;
  if (!text.toLowerCase().startsWith('http')) text = 'https://$text';
  final uri = Uri.tryParse(text);
  if (uri == null || !_hosts.contains(uri.host.toLowerCase())) return null;
  return uri;
}

String? _codeIn(Uri uri) {
  final List<String> seg;
  try {
    seg = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  } on FormatException {
    return null;
  }
  if (seg.isEmpty || seg.first == 'share') return null;
  // /reel/CODE or /username/reel/CODE
  for (var i = 0; i < 2 && i + 1 < seg.length; i++) {
    if (!_postKinds.contains(seg[i])) continue;
    final code = seg[i + 1];
    if (code == 'audio') return null; // /reels/audio/ID is a sound page
    return _code.hasMatch(code) ? code : null;
  }
  return null;
}

/// The post code in an Instagram link (post, reel or IGTV), or null. Also
/// looks behind a "log in first" redirect (`/accounts/login/?next=…`).
String? instagramShortcode(String input) {
  final uri = _instagramUri(input);
  if (uri == null) return null;
  final code = _codeIn(uri);
  if (code != null) return code;
  if (uri.path.startsWith('/accounts/login')) {
    final String? next;
    try {
      next = uri.queryParameters['next'];
    } on FormatException {
      return null;
    }
    if (next == null) return null;
    final target = Uri.tryParse(next);
    return target == null ? null : _codeIn(target);
  }
  return null;
}

/// The page to open for [input], or null when it is not a link to one post.
/// Short `/share/…` links are kept: the site redirects them to the post.
String? normalizeInstagramUrl(String input) {
  final uri = _instagramUri(input);
  if (uri == null) return null;
  final code = _codeIn(uri);
  if (code != null) return 'https://www.instagram.com/p/$code/';
  final seg = uri.path.split('/').where((s) => s.isNotEmpty).toList();
  if (seg.length >= 2 && seg.first == 'share' && seg.skip(1).every(_isShare)) {
    return 'https://www.instagram.com/${seg.join('/')}/';
  }
  return null;
}

bool _isShare(String s) => _postKinds.contains(s) || _code.hasMatch(s);

/// Numeric media id behind a post [code].
String instagramMediaId(String code) {
  // Longer codes are the normal code plus a 28-character access suffix.
  final short = code.length > 28 ? code.substring(0, code.length - 28) : code;
  var n = BigInt.zero;
  for (final c in short.split('')) {
    n = n * BigInt.from(64) + BigInt.from(_alphabet.indexOf(c));
  }
  return n.toString();
}

/// Only Instagram's own media servers are downloaded from.
bool isInstagramMediaUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.scheme != 'https') return false;
  final host = uri.host.toLowerCase();
  return host.endsWith('.cdninstagram.com') || host.endsWith('.fbcdn.net');
}

/// What the native side found on one page.
class InstagramPage {
  const InstagramPage({
    required this.url,
    this.scripts = const [],
    this.videos = const [],
    this.problem,
  });

  /// Address after redirects.
  final String url;

  /// Text of the page's data scripts.
  final List<String> scripts;

  /// Addresses of `<video>` elements.
  final List<String> videos;

  /// `login`, `blocked` or `unavailable` when the site said so.
  final String? problem;

  static InstagramPage fromMap(Map<Object?, Object?> m) {
    List<String> strings(Object? v) =>
        v is List ? v.whereType<String>().toList() : const [];
    return InstagramPage(
      url: m['url'] as String? ?? '',
      scripts: strings(m['scripts']),
      videos: strings(m['videos']),
      problem: m['problem'] as String?,
    );
  }
}

/// [code] is `login`, `blocked`, `unavailable`, `no_stream` (a post without
/// video) or `empty` (the page had no readable post).
class InstagramException implements Exception {
  const InstagramException(this.code);
  final String code;

  @override
  String toString() => 'InstagramException($code)';
}

/// Opens [url] with [readPage] and returns the post's videos (several for a
/// carousel). Falls back to the public embed page when the post page shows
/// nothing.
Future<List<YoutubeVideo>> resolveInstagram(
  String url,
  Future<InstagramPage> Function(String url) readPage,
) async {
  final page = await readPage(url);
  if (page.problem == 'unavailable') {
    throw const InstagramException('unavailable');
  }
  final code = instagramShortcode(page.url) ?? instagramShortcode(url);
  var videos = parseInstagramPost(page.scripts, code);
  if (videos == null && code != null) {
    final embed =
        await readPage('https://www.instagram.com/p/$code/embed/captioned/');
    videos = parseInstagramPost(embed.scripts, code);
    if (videos == null) {
      // The embed page holds this one post, so its player is the right one.
      final src = embed.videos.where(isInstagramMediaUrl).firstOrNull;
      if (src != null) {
        videos = [
          YoutubeVideo(title: 'Instagram', formats: _formats([(src, 0)], true)),
        ];
      }
    }
  }
  if (videos == null) throw InstagramException(page.problem ?? 'empty');
  if (videos.isEmpty) throw const InstagramException('no_stream');
  return videos;
}

/// The videos of post [code] found in a page's data [scripts]: empty when
/// the post has only photos, null when the post is not there.
List<YoutubeVideo>? parseInstagramPost(List<String> scripts, String? code) {
  final id = code == null ? null : instagramMediaId(code);
  List<YoutubeVideo>? exact;
  List<YoutubeVideo>? main;

  List<YoutubeVideo>? better(List<YoutubeVideo>? a, List<YoutubeVideo>? b) =>
      a == null || (b != null && b.length > a.length) ? b : a;

  void walk(Object? v, String? key) {
    if (v is List) {
      for (final e in v) {
        walk(e, null);
      }
    } else if (v is Map<String, dynamic>) {
      if (_isMedia(v)) {
        if (code != null && _isPost(v, code, id!)) {
          exact = better(exact, _videosOf(v));
        } else if (key == 'if_not_gated_logged_out') {
          // The page's own post; other posts ("more from…") sit elsewhere.
          main = better(main, _videosOf(v));
        }
      }
      v.forEach((k, e) => walk(e, k));
    }
  }

  for (final s in scripts) {
    for (final json in _documents(s)) {
      walk(json, null);
    }
  }
  return exact ?? main;
}

/// JSON documents in one script: the script itself, or the string-encoded
/// `contextJSON` of the embed page.
Iterable<Object?> _documents(String script) sync* {
  try {
    yield jsonDecode(script);
    return;
  } on FormatException {
    // Not a pure JSON script.
  }
  for (final m in RegExp(r'"contextJSON"\s*:\s*("(?:[^"\\]|\\.)*")')
      .allMatches(script)) {
    try {
      yield jsonDecode(jsonDecode(m.group(1)!) as String);
    } on FormatException {
      continue;
    }
  }
}

const List<String> _mediaKeys = [
  'video_versions', 'carousel_media', 'image_versions2', // app API shape
  'video_url', 'is_video', 'edge_sidecar_to_children', // older web shape
];

bool _isMedia(Map<String, dynamic> m) => _mediaKeys.any(m.containsKey);

bool _isPost(Map<String, dynamic> m, String code, String id) =>
    m['code'] == code ||
    m['shortcode'] == code ||
    '${m['pk']}' == id ||
    '${m['id']}'.split('_').first == id;

/// Null when the post has a video but the page does not say where it is.
List<YoutubeVideo>? _videosOf(Map<String, dynamic> post) {
  final carousel = post['carousel_media'];
  final sidecar = _at(post, ['edge_sidecar_to_children', 'edges']);
  final items = <Map<String, dynamic>>[
    if (carousel is List && carousel.isNotEmpty)
      ...carousel.whereType<Map<String, dynamic>>()
    else if (sidecar is List && sidecar.isNotEmpty)
      ...sidecar
          .map((e) => _at(e, ['node']))
          .whereType<Map<String, dynamic>>()
    else
      post,
  ];
  final user = _text(_at(post, ['user', 'username'])) ??
      _text(_at(post, ['owner', 'username']));
  final title = _title(post) ?? (user == null ? 'Instagram' : '@$user');
  final out = <YoutubeVideo>[];
  var missing = false;
  for (final m in items) {
    final sources = _sources(m);
    if (sources.isEmpty) {
      if (m['media_type'] == 2 || m['is_video'] == true) missing = true;
      continue;
    }
    final seconds = m['video_duration'];
    out.add(YoutubeVideo(
      title: title,
      uploader: user == null ? null : '@$user',
      durationS: seconds is num ? seconds.round() : 0,
      thumbnail: _thumbnail(m) ?? _thumbnail(post),
      formats: _formats(sources, m['has_audio'] != false),
    ));
  }
  return out.isEmpty && missing ? null : out;
}

/// Video addresses with their short side ("720p" of a 720×1280 reel).
List<(String, int)> _sources(Map<String, dynamic> m) {
  final out = <(String, int)>[];
  void add(Object? url, Object? w, Object? h) {
    if (url is! String || !isInstagramMediaUrl(url)) return;
    final side = w is num && h is num ? (w < h ? w : h).toInt() : 0;
    if (out.every((s) => s.$2 != side)) out.add((url, side));
  }

  final versions = m['video_versions'];
  if (versions is List) {
    for (final v in versions) {
      if (v is Map) add(v['url'], v['width'], v['height']);
    }
  }
  if (out.isEmpty) {
    add(m['video_url'], _at(m, ['dimensions', 'width']),
        _at(m, ['dimensions', 'height']));
  }
  out.sort((a, b) => b.$2.compareTo(a.$2));
  return out;
}

List<YoutubeFormat> _formats(List<(String, int)> sources, bool audio) => [
      for (final (url, side) in sources)
        YoutubeFormat(
            id: 'ig-v$side', kind: YoutubeKind.video, height: side, url: url),
      if (audio)
        YoutubeFormat(
            id: 'ig-a', kind: YoutubeKind.audio, url: sources.first.$1),
    ];

String? _title(Map<String, dynamic> post) {
  final caption = _text(_at(post, ['caption', 'text'])) ??
      _text(_at(post, ['edge_media_to_caption', 'edges', 0, 'node', 'text']));
  return caption
      ?.split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .firstOrNull;
}

String? _thumbnail(Map<String, dynamic> m) {
  final candidates = _at(m, ['image_versions2', 'candidates']);
  if (candidates is List) {
    // Listed large to small; the smallest one that is still sharp at 120 dp.
    String? best;
    for (final c in candidates) {
      if (c is! Map || c['url'] is! String) continue;
      final w = c['width'];
      if (best == null || (w is num && w >= 320)) best = c['url'] as String;
    }
    if (best != null) return best;
  }
  return _text(m['display_url']);
}

String? _text(Object? v) => v is String && v.trim().isNotEmpty ? v : null;

Object? _at(Object? v, List<Object> path) {
  for (final p in path) {
    if (p is int && v is List && p < v.length) {
      v = v[p];
    } else if (p is String && v is Map) {
      v = v[p];
    } else {
      return null;
    }
  }
  return v;
}
