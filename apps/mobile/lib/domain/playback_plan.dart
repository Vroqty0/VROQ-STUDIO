import 'package:project_format/project_format.dart';

/// What one entry of a preview playlist shows.
enum SegmentKind { video, audio, image, gap }

/// One entry of the native preview playlist. Video and audio segments play
/// [path] from [sourceInUs]; stills and gaps play silence for [durationUs]
/// while the preview overlays the picture (or black).
class PlaybackSegment {
  const PlaybackSegment({
    required this.kind,
    required this.timelineStartUs,
    required this.durationUs,
    this.path,
    this.sourceInUs = 0,
    this.assetId,
  });

  final SegmentKind kind;
  final int timelineStartUs;
  final int durationUs;
  final String? path;
  final int sourceInUs;
  final String? assetId;

  int get timelineEndUs => timelineStartUs + durationUs;

  /// Whether the native player decodes [path] (otherwise it plays silence).
  bool get isMedia => kind == SegmentKind.video || kind == SegmentKind.audio;

  Map<String, Object?> toChannel() => {
        'path': isMedia ? path : null,
        'startUs': sourceInUs,
        'endUs': sourceInUs + durationUs,
        'durationUs': durationUs,
      };

  @override
  bool operator ==(Object other) =>
      other is PlaybackSegment &&
      other.kind == kind &&
      other.timelineStartUs == timelineStartUs &&
      other.durationUs == durationUs &&
      other.path == path &&
      other.sourceInUs == sourceInUs &&
      other.assetId == assetId;

  @override
  int get hashCode => Object.hash(
      kind, timelineStartUs, durationUs, path, sourceInUs, assetId);

  @override
  String toString() =>
      'PlaybackSegment(${kind.name}, $timelineStartUs+$durationUs, $path@$sourceInUs)';
}

/// An extra audio track mixed under the main track (preview and export).
/// Segments are audio or gap only, gap-free from 0.
class AudioBed {
  const AudioBed({required this.trackId, required this.segments});

  final String trackId;
  final List<PlaybackSegment> segments;

  int get durationUs => segments.isEmpty ? 0 : segments.last.timelineEndUs;

  List<Map<String, Object?>> toChannel() =>
      [for (final s in segments) s.toChannel()];

  @override
  bool operator ==(Object other) =>
      other is AudioBed &&
      other.trackId == trackId &&
      _sameList(other.segments, segments);

  @override
  int get hashCode => Object.hash(trackId, Object.hashAll(segments));
}

bool _sameList<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Ordered, gap-free playlist covering 0..[durationUs] of one track, plus
/// the other audio tracks ([beds]) that play along with it.
class PlaybackPlan {
  const PlaybackPlan({
    required this.segments,
    this.trackId,
    this.muted = false,
    this.beds = const [],
    this.isAudioOnly = false,
  });

  static const PlaybackPlan empty = PlaybackPlan(segments: []);

  final List<PlaybackSegment> segments;

  /// Track the plan was built from (null when nothing is playable).
  final String? trackId;
  final bool muted;

  /// Unmuted audio tracks other than the main one, mixed in. When the main
  /// track is a video track they are cut at its end; when it is an audio
  /// track the main track is padded with silence to the longest bed.
  final List<AudioBed> beds;

  /// Whether the main track is an audio track (no picture at all).
  final bool isAudioOnly;

  bool get isEmpty => segments.isEmpty;
  int get durationUs => segments.isEmpty ? 0 : segments.last.timelineEndUs;

  /// Segment index and offset inside it for a timeline time (clamped).
  ({int index, int offsetUs}) locate(int timelineUs) {
    if (segments.isEmpty) return (index: 0, offsetUs: 0);
    if (timelineUs <= 0) return (index: 0, offsetUs: 0);
    // Binary search for the last segment starting at or before the time.
    var lo = 0;
    var hi = segments.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (segments[mid].timelineStartUs <= timelineUs) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    final s = segments[lo];
    final offset = timelineUs - s.timelineStartUs;
    return (index: lo, offsetUs: offset.clamp(0, s.durationUs));
  }

  /// Timeline time for a native playlist position (clamped).
  int timelineTimeAt(int index, int offsetUs) {
    if (segments.isEmpty) return 0;
    final i = index.clamp(0, segments.length - 1);
    final s = segments[i];
    return s.timelineStartUs + offsetUs.clamp(0, s.durationUs);
  }

  PlaybackSegment? segmentAt(int timelineUs) =>
      segments.isEmpty ? null : segments[locate(timelineUs).index];

  /// Same main playlist (muting is applied separately, without reload).
  bool sameSegments(PlaybackPlan other) =>
      _sameList(other.segments, segments);

  /// Same mixed-in audio tracks.
  bool sameBeds(PlaybackPlan other) => _sameList(other.beds, beds);
}

/// Builds the preview playlist for [m].
///
/// The main track is the first visible video track with clips, otherwise
/// the first audio track with clips. Every other unmuted audio track with
/// clips becomes an [AudioBed]. Gaps become silent black segments;
/// overlapping clips are cut at the next clip's start.
/// [pathFor] maps an asset to its absolute file path (null = missing).
PlaybackPlan buildPlaybackPlan(
  ProjectManifest m,
  String? Function(AssetRef asset) pathFor,
) {
  Track? track;
  for (final t in m.tracks) {
    if (t.kind == TrackKind.video && !t.hidden && t.clips.isNotEmpty) {
      track = t;
      break;
    }
  }
  if (track == null) {
    for (final t in m.tracks) {
      if (t.kind == TrackKind.audio && t.clips.isNotEmpty) {
        track = t;
        break;
      }
    }
  }
  if (track == null) return PlaybackPlan.empty;

  final assets = {for (final a in m.assets) a.id: a};
  var main = _segmentsFor(track, assets, pathFor, audioOnly: false);
  final mainEnd = main.isEmpty ? 0 : main.last.timelineEndUs;

  final beds = <AudioBed>[];
  for (final t in m.tracks) {
    if (t.kind != TrackKind.audio || t.id == track.id) continue;
    if (t.muted || t.clips.isEmpty) continue;
    var segs = _segmentsFor(t, assets, pathFor, audioOnly: true);
    if (track.kind == TrackKind.video) segs = _cutAt(segs, mainEnd);
    // A bed of nothing but silence adds nothing.
    while (segs.isNotEmpty && segs.last.kind == SegmentKind.gap) {
      segs = segs.sublist(0, segs.length - 1);
    }
    if (segs.isEmpty) continue;
    beds.add(AudioBed(trackId: t.id, segments: List.unmodifiable(segs)));
  }

  if (track.kind == TrackKind.audio) {
    // Audio-only timeline: play until the longest track ends.
    final end = beds.fold(mainEnd, (e, b) => b.durationUs > e ? b.durationUs : e);
    if (end > mainEnd) {
      main = [
        ...main,
        PlaybackSegment(
          kind: SegmentKind.gap,
          timelineStartUs: mainEnd,
          durationUs: end - mainEnd,
        ),
      ];
    }
  }

  return PlaybackPlan(
    segments: List.unmodifiable(main),
    trackId: track.id,
    muted: track.muted,
    beds: List.unmodifiable(beds),
    isAudioOnly: track.kind == TrackKind.audio,
  );
}

/// Gap-free segments of one track from 0. With [audioOnly] every playable
/// clip is heard as audio and stills become silence.
List<PlaybackSegment> _segmentsFor(
  Track track,
  Map<String, AssetRef> assets,
  String? Function(AssetRef asset) pathFor, {
  required bool audioOnly,
}) {
  final clips = [...track.clips]..sort((a, b) => a.startUs.compareTo(b.startUs));
  final out = <PlaybackSegment>[];
  var cursor = 0;

  void gap(int until) {
    if (until > cursor) {
      out.add(PlaybackSegment(
        kind: SegmentKind.gap,
        timelineStartUs: cursor,
        durationUs: until - cursor,
      ));
      cursor = until;
    }
  }

  for (var i = 0; i < clips.length; i++) {
    final c = clips[i];
    final nextStart = i + 1 < clips.length ? clips[i + 1].startUs : null;
    gap(c.startUs);
    final start = c.startUs < cursor ? cursor : c.startUs;
    var end = c.endUs;
    if (nextStart != null && nextStart < end) end = nextStart;
    if (end <= start) continue;
    final skipped = start - c.startUs;
    final asset = assets[c.assetId];
    final path = asset == null ? null : pathFor(asset);
    final kind = audioOnly
        ? switch (asset?.kind) {
            AssetKind.video || AssetKind.audio when path != null =>
              SegmentKind.audio,
            _ => SegmentKind.gap,
          }
        : switch (asset?.kind) {
            AssetKind.video when path != null => SegmentKind.video,
            AssetKind.audio when path != null => SegmentKind.audio,
            AssetKind.image when path != null => SegmentKind.image,
            _ => SegmentKind.gap, // missing file: keep timing, show black
          };
    if (kind == SegmentKind.gap) {
      gap(end);
      continue;
    }
    out.add(PlaybackSegment(
      kind: kind,
      timelineStartUs: start,
      durationUs: end - start,
      path: path,
      sourceInUs: c.sourceInUs + skipped,
      assetId: c.assetId,
    ));
    cursor = end;
  }
  return out;
}

/// [segs] ending no later than [endUs].
List<PlaybackSegment> _cutAt(List<PlaybackSegment> segs, int endUs) {
  final out = <PlaybackSegment>[];
  for (final s in segs) {
    if (s.timelineStartUs >= endUs) break;
    if (s.timelineEndUs <= endUs) {
      out.add(s);
    } else {
      out.add(PlaybackSegment(
        kind: s.kind,
        timelineStartUs: s.timelineStartUs,
        durationUs: endUs - s.timelineStartUs,
        path: s.path,
        sourceInUs: s.sourceInUs,
        assetId: s.assetId,
      ));
    }
  }
  return out;
}
