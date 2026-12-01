import 'ids.dart';
import 'validation.dart';

/// Version written by this build. Older files are migrated on load
/// (see migration.dart); newer files are refused rather than corrupted.
const int kCurrentFormatVersion = 1;

// ---------------------------------------------------------------------------
// JSON helpers
// ---------------------------------------------------------------------------

Map<String, dynamic> asJsonMap(Object? v, String what) {
  if (v is Map<String, dynamic>) return v;
  if (v is Map) return v.cast<String, dynamic>();
  throw FormatException('Expected object for "$what"');
}

T _req<T>(Map<String, dynamic> m, String key) {
  final v = m[key];
  if (v is T) return v;
  throw FormatException('Invalid or missing "$key"');
}

T _opt<T>(Map<String, dynamic> m, String key, T fallback) {
  final v = m[key];
  if (v == null) return fallback;
  if (v is T) return v;
  throw FormatException('Invalid "$key"');
}

List<T> _list<T>(
  Map<String, dynamic> m,
  String key,
  T Function(Map<String, dynamic>) parse,
) {
  final v = m[key];
  if (v == null) return <T>[];
  if (v is! List) throw FormatException('Expected list for "$key"');
  return v.map((e) => parse(asJsonMap(e, key))).toList();
}

DateTime _date(Map<String, dynamic> m, String key) {
  final s = _req<String>(m, key);
  final d = DateTime.tryParse(s);
  if (d == null) throw FormatException('Invalid date "$key"');
  return d.toUtc();
}

void _checkId(String id, String what) {
  if (!isValidId(id)) throw FormatException('Invalid id for $what');
}

// ---------------------------------------------------------------------------
// Timeline settings
// ---------------------------------------------------------------------------

enum AspectPreset {
  portrait9x16('9:16', 1080, 1920),
  landscape16x9('16:9', 1920, 1080),
  square1x1('1:1', 1080, 1080),
  portrait4x5('4:5', 1080, 1350),
  custom('custom', 0, 0);

  const AspectPreset(this.id, this.defaultWidth, this.defaultHeight);
  final String id;
  final int defaultWidth;
  final int defaultHeight;

  static AspectPreset fromId(String id) => AspectPreset.values.firstWhere(
        (p) => p.id == id,
        orElse: () => throw FormatException('Unknown aspect preset "$id"'),
      );
}

class TimelineSettings {
  const TimelineSettings({
    required this.width,
    required this.height,
    required this.fpsNum,
    required this.fpsDen,
    required this.aspect,
  });

  /// Defaults recommended by the spec (1080x1920 for Shorts, etc.).
  factory TimelineSettings.forPreset(AspectPreset preset, {int fps = 30}) {
    if (preset == AspectPreset.custom) {
      throw ArgumentError('Custom preset requires explicit width/height');
    }
    return TimelineSettings(
      width: preset.defaultWidth,
      height: preset.defaultHeight,
      fpsNum: fps,
      fpsDen: 1,
      aspect: preset,
    );
  }

  final int width;
  final int height;
  final int fpsNum;
  final int fpsDen;
  final AspectPreset aspect;

  double get fps => fpsNum / fpsDen;

  void validate() {
    if (!isValidDimension(width) || !isValidDimension(height)) {
      throw const FormatException('Resolution must be even and 16..8192');
    }
    if (fpsNum <= 0 || fpsDen <= 0 || fps > 240) {
      throw const FormatException('Invalid frame rate');
    }
  }

  Map<String, dynamic> toJson() => {
        'width': width,
        'height': height,
        'fpsNum': fpsNum,
        'fpsDen': fpsDen,
        'aspect': aspect.id,
      };

  factory TimelineSettings.fromJson(Map<String, dynamic> m) {
    final t = TimelineSettings(
      width: _req<int>(m, 'width'),
      height: _req<int>(m, 'height'),
      fpsNum: _req<int>(m, 'fpsNum'),
      fpsDen: _req<int>(m, 'fpsDen'),
      aspect: AspectPreset.fromId(_req<String>(m, 'aspect')),
    );
    t.validate();
    return t;
  }

  @override
  bool operator ==(Object other) =>
      other is TimelineSettings &&
      other.width == width &&
      other.height == height &&
      other.fpsNum == fpsNum &&
      other.fpsDen == fpsDen &&
      other.aspect == aspect;

  @override
  int get hashCode => Object.hash(width, height, fpsNum, fpsDen, aspect);
}

// ---------------------------------------------------------------------------
// Assets, tracks, clips (schema defined now; editing arrives in Phase 3)
// ---------------------------------------------------------------------------

enum AssetKind { video, audio, image, font, subtitle }

int? _optInt(Map<String, dynamic> m, String key) {
  final v = m[key];
  if (v == null) return null;
  if (v is int) {
    if (v < 0) throw FormatException('Negative "$key"');
    return v;
  }
  throw FormatException('Invalid "$key"');
}

/// Technical metadata read from a media file when it was imported
/// (Android: MediaMetadataRetriever / MediaExtractor; later: FFmpeg probe).
/// Every field is optional because not every container reports everything.
class MediaInfo {
  const MediaInfo({
    this.durationUs,
    this.width,
    this.height,
    this.rotation = 0,
    this.frameRate,
    this.videoCodec,
    this.audioCodec,
    this.sampleRate,
    this.channels,
    this.bitrateBps,
    this.mimeType,
  });

  final int? durationUs;

  /// Stored (encoded) size; see [displayWidth] for the rotated size.
  final int? width;
  final int? height;

  /// Clockwise rotation the player must apply: 0, 90, 180 or 270.
  final int rotation;
  final double? frameRate;
  final String? videoCodec;
  final String? audioCodec;
  final int? sampleRate;
  final int? channels;
  final int? bitrateBps;
  final String? mimeType;

  bool get _swapped => rotation == 90 || rotation == 270;
  int? get displayWidth => _swapped ? height : width;
  int? get displayHeight => _swapped ? width : height;

  Map<String, dynamic> toJson() => {
        if (durationUs != null) 'durationUs': durationUs,
        if (width != null) 'width': width,
        if (height != null) 'height': height,
        if (rotation != 0) 'rotation': rotation,
        if (frameRate != null) 'frameRate': frameRate,
        if (videoCodec != null) 'videoCodec': videoCodec,
        if (audioCodec != null) 'audioCodec': audioCodec,
        if (sampleRate != null) 'sampleRate': sampleRate,
        if (channels != null) 'channels': channels,
        if (bitrateBps != null) 'bitrateBps': bitrateBps,
        if (mimeType != null) 'mimeType': mimeType,
      };

  factory MediaInfo.fromJson(Map<String, dynamic> m) {
    final rotation = _optInt(m, 'rotation') ?? 0;
    if (!const {0, 90, 180, 270}.contains(rotation)) {
      throw const FormatException('Invalid rotation');
    }
    final fr = m['frameRate'];
    if (fr != null && (fr is! num || fr <= 0 || fr > 1000)) {
      throw const FormatException('Invalid frameRate');
    }
    return MediaInfo(
      durationUs: _optInt(m, 'durationUs'),
      width: _optInt(m, 'width'),
      height: _optInt(m, 'height'),
      rotation: rotation,
      frameRate: (fr as num?)?.toDouble(),
      videoCodec: _opt<String?>(m, 'videoCodec', null),
      audioCodec: _opt<String?>(m, 'audioCodec', null),
      sampleRate: _optInt(m, 'sampleRate'),
      channels: _optInt(m, 'channels'),
      bitrateBps: _optInt(m, 'bitrateBps'),
      mimeType: _opt<String?>(m, 'mimeType', null),
    );
  }
}

class AssetRef {
  const AssetRef({
    required this.id,
    required this.kind,
    required this.relativePath,
    this.sha256,
    this.sizeBytes,
    this.name,
    this.media,
  });

  final String id;
  final AssetKind kind;

  /// Path relative to the project folder (forward slashes).
  final String relativePath;

  /// Content hash used for reliable relinking of moved media.
  final String? sha256;
  final int? sizeBytes;

  /// Original file name shown to the user (the copy on disk is named by id).
  final String? name;
  final MediaInfo? media;

  /// Name for the UI: original name, else the stored file name.
  String get displayName => name ?? relativePath.split('/').last;

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind.name,
        'relativePath': relativePath,
        if (sha256 != null) 'sha256': sha256,
        if (sizeBytes != null) 'sizeBytes': sizeBytes,
        if (name != null) 'name': name,
        if (media != null) 'media': media!.toJson(),
      };

  factory AssetRef.fromJson(Map<String, dynamic> m) {
    final id = _req<String>(m, 'id');
    _checkId(id, 'asset');
    final rel = _req<String>(m, 'relativePath');
    if (!isSafeRelativePath(rel)) {
      throw const FormatException('Asset path must be relative and inside');
    }
    return AssetRef(
      id: id,
      kind: AssetKind.values.byName(_req<String>(m, 'kind')),
      relativePath: rel,
      sha256: _opt<String?>(m, 'sha256', null),
      sizeBytes: _optInt(m, 'sizeBytes'),
      name: _opt<String?>(m, 'name', null),
      media: m['media'] == null
          ? null
          : MediaInfo.fromJson(asJsonMap(m['media'], 'media')),
    );
  }
}

class Clip {
  const Clip({
    required this.id,
    required this.assetId,
    required this.startUs,
    required this.sourceInUs,
    required this.durationUs,
  });

  final String id;
  final String assetId;
  final int startUs;
  final int sourceInUs;
  final int durationUs;

  int get endUs => startUs + durationUs;

  Map<String, dynamic> toJson() => {
        'id': id,
        'assetId': assetId,
        'startUs': startUs,
        'sourceInUs': sourceInUs,
        'durationUs': durationUs,
      };

  factory Clip.fromJson(Map<String, dynamic> m) {
    final c = Clip(
      id: _req<String>(m, 'id'),
      assetId: _req<String>(m, 'assetId'),
      startUs: _req<int>(m, 'startUs'),
      sourceInUs: _req<int>(m, 'sourceInUs'),
      durationUs: _req<int>(m, 'durationUs'),
    );
    _checkId(c.id, 'clip');
    if (c.startUs < 0 || c.sourceInUs < 0 || c.durationUs <= 0) {
      throw const FormatException('Invalid clip timing');
    }
    return c;
  }
}

enum TrackKind { video, audio, text, subtitle, overlay }

class Track {
  const Track({
    required this.id,
    required this.kind,
    required this.name,
    this.locked = false,
    this.hidden = false,
    this.muted = false,
    this.clips = const [],
  });

  final String id;
  final TrackKind kind;
  final String name;
  final bool locked;
  final bool hidden;
  final bool muted;
  final List<Clip> clips;

  /// End of the last clip on this track, in microseconds.
  int get endUs => clips.fold(0, (e, c) => c.endUs > e ? c.endUs : e);

  Track copyWith({
    String? name,
    bool? locked,
    bool? hidden,
    bool? muted,
    List<Clip>? clips,
  }) =>
      Track(
        id: id,
        kind: kind,
        name: name ?? this.name,
        locked: locked ?? this.locked,
        hidden: hidden ?? this.hidden,
        muted: muted ?? this.muted,
        clips: clips ?? this.clips,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind.name,
        'name': name,
        'locked': locked,
        'hidden': hidden,
        'muted': muted,
        'clips': clips.map((c) => c.toJson()).toList(),
      };

  factory Track.fromJson(Map<String, dynamic> m) {
    final id = _req<String>(m, 'id');
    _checkId(id, 'track');
    return Track(
      id: id,
      kind: TrackKind.values.byName(_req<String>(m, 'kind')),
      name: _req<String>(m, 'name'),
      locked: _opt<bool>(m, 'locked', false),
      hidden: _opt<bool>(m, 'hidden', false),
      muted: _opt<bool>(m, 'muted', false),
      clips: _list(m, 'clips', Clip.fromJson),
    );
  }
}

// ---------------------------------------------------------------------------
// Export settings
// ---------------------------------------------------------------------------

class ExportSettings {
  const ExportSettings({
    this.preset = 'custom',
    this.container = 'mp4',
    this.videoCodec = 'h264',
    this.audioCodec = 'aac',
    this.videoBitrateKbps,
    this.audioBitrateKbps = 192,
  });

  final String preset;
  final String container;
  final String videoCodec;
  final String audioCodec;
  final int? videoBitrateKbps;
  final int audioBitrateKbps;

  Map<String, dynamic> toJson() => {
        'preset': preset,
        'container': container,
        'videoCodec': videoCodec,
        'audioCodec': audioCodec,
        if (videoBitrateKbps != null) 'videoBitrateKbps': videoBitrateKbps,
        'audioBitrateKbps': audioBitrateKbps,
      };

  factory ExportSettings.fromJson(Map<String, dynamic> m) => ExportSettings(
        preset: _opt<String>(m, 'preset', 'custom'),
        container: _opt<String>(m, 'container', 'mp4'),
        videoCodec: _opt<String>(m, 'videoCodec', 'h264'),
        audioCodec: _opt<String>(m, 'audioCodec', 'aac'),
        videoBitrateKbps: _opt<int?>(m, 'videoBitrateKbps', null),
        audioBitrateKbps: _opt<int>(m, 'audioBitrateKbps', 192),
      );
}

// ---------------------------------------------------------------------------
// Manifest
// ---------------------------------------------------------------------------

class ProjectManifest {
  const ProjectManifest({
    required this.formatVersion,
    required this.id,
    required this.name,
    required this.createdAt,
    required this.modifiedAt,
    required this.timeline,
    this.tracks = const [],
    this.assets = const [],
    this.exportSettings = const ExportSettings(),
  });

  /// New empty project with one video and one audio track.
  factory ProjectManifest.create({
    required String id,
    required String name,
    required TimelineSettings timeline,
    required DateTime now,
  }) {
    final t = now.toUtc();
    return ProjectManifest(
      formatVersion: kCurrentFormatVersion,
      id: id,
      name: name,
      createdAt: t,
      modifiedAt: t,
      timeline: timeline,
      tracks: [
        Track(id: generateId(), kind: TrackKind.video, name: 'Video 1'),
        Track(id: generateId(), kind: TrackKind.audio, name: 'Audio 1'),
      ],
    );
  }

  final int formatVersion;
  final String id;
  final String name;
  final DateTime createdAt;
  final DateTime modifiedAt;
  final TimelineSettings timeline;
  final List<Track> tracks;
  final List<AssetRef> assets;
  final ExportSettings exportSettings;

  /// End of the last clip on any track, in microseconds.
  int get durationUs {
    var end = 0;
    for (final t in tracks) {
      for (final c in t.clips) {
        if (c.endUs > end) end = c.endUs;
      }
    }
    return end;
  }

  ProjectManifest copyWith({
    String? id,
    String? name,
    DateTime? createdAt,
    DateTime? modifiedAt,
    TimelineSettings? timeline,
    List<Track>? tracks,
    List<AssetRef>? assets,
    ExportSettings? exportSettings,
  }) =>
      ProjectManifest(
        formatVersion: formatVersion,
        id: id ?? this.id,
        name: name ?? this.name,
        createdAt: createdAt ?? this.createdAt,
        modifiedAt: modifiedAt ?? this.modifiedAt,
        timeline: timeline ?? this.timeline,
        tracks: tracks ?? this.tracks,
        assets: assets ?? this.assets,
        exportSettings: exportSettings ?? this.exportSettings,
      );

  Map<String, dynamic> toJson() => {
        'format': 'vroq',
        'formatVersion': formatVersion,
        'id': id,
        'name': name,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'modifiedAt': modifiedAt.toUtc().toIso8601String(),
        'timeline': timeline.toJson(),
        'tracks': tracks.map((t) => t.toJson()).toList(),
        'assets': assets.map((a) => a.toJson()).toList(),
        'export': exportSettings.toJson(),
      };

  /// Parses an already-migrated manifest (see [migrateManifestJson]).
  factory ProjectManifest.fromJson(Map<String, dynamic> m) {
    if (m['format'] != 'vroq') {
      throw const FormatException('Not a VROQ project manifest');
    }
    final id = _req<String>(m, 'id');
    _checkId(id, 'project');
    final name = _req<String>(m, 'name');
    if (validateProjectName(name) != null) {
      throw const FormatException('Invalid project name');
    }
    final manifest = ProjectManifest(
      formatVersion: _req<int>(m, 'formatVersion'),
      id: id,
      name: name,
      createdAt: _date(m, 'createdAt'),
      modifiedAt: _date(m, 'modifiedAt'),
      timeline:
          TimelineSettings.fromJson(asJsonMap(m['timeline'], 'timeline')),
      tracks: _list(m, 'tracks', Track.fromJson),
      assets: _list(m, 'assets', AssetRef.fromJson),
      exportSettings: m['export'] == null
          ? const ExportSettings()
          : ExportSettings.fromJson(asJsonMap(m['export'], 'export')),
    );
    final assetIds = manifest.assets.map((a) => a.id).toSet();
    for (final t in manifest.tracks) {
      for (final c in t.clips) {
        if (!assetIds.contains(c.assetId)) {
          throw FormatException('Clip ${c.id} references unknown asset');
        }
      }
    }
    return manifest;
  }
}
