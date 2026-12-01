import 'package:project_format/project_format.dart';

import 'playback_plan.dart';

/// Output size choices offered in the export sheet.
enum ExportQuality {
  /// The timeline's own size (e.g. 1080×1920).
  full,

  /// Short side scaled down to 720 px (smaller, faster).
  hd720,
}

/// Why a timeline cannot be exported yet.
enum ExportBlocker {
  /// Nothing on the timeline.
  empty,

  /// Every segment is a gap or a missing file: the result would be black.
  nothingVisible,

  /// Audio-only timeline where every track is muted, empty or missing.
  nothingAudible,
}

class ExportUnavailable implements Exception {
  const ExportUnavailable(this.reason);
  final ExportBlocker reason;

  @override
  String toString() => 'ExportUnavailable(${reason.name})';
}

/// Shortest piece the exporter accepts. Media3 clips and image durations
/// work in milliseconds, so anything below one is dropped (it cannot be
/// seen at any frame rate we offer).
const int minExportSegmentUs = 1000;

/// Output size for [quality], always even (H.264 encoders need that).
({int width, int height}) exportSize(TimelineSettings t, ExportQuality quality) {
  var w = t.width;
  var h = t.height;
  if (quality == ExportQuality.hd720) {
    final short = w < h ? w : h;
    if (short > 720) {
      w = (w * 720 / short).round();
      h = (h * 720 / short).round();
    }
  }
  int even(int v) => v < 2 ? 2 : v - (v % 2);
  return (width: even(w), height: even(h));
}

/// Integer frames per second for the encoder (rounded, 1..120).
int exportFps(TimelineSettings t) {
  if (t.fpsNum <= 0 || t.fpsDen <= 0) return 30;
  return (t.fpsNum / t.fpsDen).round().clamp(1, 120);
}

/// One entry of the native export sequence.
class ExportItem {
  const ExportItem._(this.kind, this.durationUs, this.path, this.startUs);

  /// Part of a video file: [path] from [startUs] for [durationUs].
  const ExportItem.video(String path, int startUs, int durationUs)
      : this._('video', durationUs, path, startUs);

  /// Sound of [path] from [startUs] for [durationUs] (picture ignored).
  const ExportItem.audio(String path, int startUs, int durationUs)
      : this._('audio', durationUs, path, startUs);

  /// A still image shown for [durationUs].
  const ExportItem.image(String path, int durationUs)
      : this._('image', durationUs, path, 0);

  /// Black (and silent) for [durationUs].
  const ExportItem.gap(int durationUs) : this._('gap', durationUs, null, 0);

  final String kind;
  final int durationUs;
  final String? path;
  final int startUs;

  bool get _ranged => kind == 'video' || kind == 'audio';

  Map<String, Object?> toChannel() => {
        'kind': kind,
        'durationUs': durationUs,
        if (path != null) 'path': path,
        if (_ranged) 'startUs': startUs,
        if (_ranged) 'endUs': startUs + durationUs,
      };

  @override
  bool operator ==(Object other) =>
      other is ExportItem &&
      other.kind == kind &&
      other.durationUs == durationUs &&
      other.path == path &&
      other.startUs == startUs;

  @override
  int get hashCode => Object.hash(kind, durationUs, path, startUs);

  @override
  String toString() => 'ExportItem($kind, $path@$startUs+$durationUs)';
}

/// Everything the native exporter needs for one file: an MP4 (picture
/// track plus mixed sound) or, for audio-only timelines, an M4A.
class ExportRequest {
  const ExportRequest({
    required this.items,
    required this.width,
    required this.height,
    required this.fps,
    required this.muted,
    required this.fileName,
    this.videoBitrateBps,
    this.audioOnly = false,
    this.beds = const [],
  });

  /// Main sequence: the picture track (video mode) or the first audible
  /// audio track (audio mode).
  final List<ExportItem> items;
  final int width;
  final int height;
  final int fps;

  /// Whether the main sequence's own sound is left out (track muted).
  final bool muted;

  /// Suggested file name, e.g. `My project.mp4` / `My project.m4a`.
  final String fileName;

  /// From the project's export settings; null lets the exporter pick
  /// (about 0.1 bit per pixel per frame).
  final int? videoBitrateBps;

  /// AAC in an M4A file, no picture.
  final bool audioOnly;

  /// Other audio tracks mixed in, each a gap-free sequence from 0 (audio
  /// and gap items), never longer than the main sequence in video mode.
  final List<List<ExportItem>> beds;

  int get durationUs {
    var d = _length(items);
    if (audioOnly) {
      for (final b in beds) {
        final l = _length(b);
        if (l > d) d = l;
      }
    }
    return d;
  }

  /// Whether the file will have a sound track at all.
  bool get hasSound => !muted || beds.isNotEmpty;

  Map<String, Object?> toChannel() => {
        'mode': audioOnly ? 'audio' : 'video',
        'items': [for (final i in items) i.toChannel()],
        'beds': [
          for (final b in beds) [for (final i in b) i.toChannel()],
        ],
        'width': width,
        'height': height,
        'fps': fps,
        'muted': muted,
        'fileName': fileName,
        if (videoBitrateBps != null) 'videoBitrateBps': videoBitrateBps,
      };
}

int _length(List<ExportItem> items) =>
    items.fold(0, (sum, i) => sum + i.durationUs);

/// File name from a project name: no path separators or control
/// characters, at most 60 characters, never empty.
String exportFileName(String projectName, {String extension = 'mp4'}) {
  var n = projectName
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
      .trim();
  while (n.startsWith('.')) {
    n = n.substring(1);
  }
  if (n.length > 60) n = n.substring(0, 60).trim();
  if (n.isEmpty) n = 'VROQ';
  return '$n.$extension';
}

/// Turns the preview plan into an export request.
///
/// Exports exactly what the preview plays: the first visible video track,
/// cut and ordered the same way, with the other unmuted audio tracks mixed
/// in (cut at the picture's end). A timeline without a visible video track
/// becomes an M4A of all unmuted audio tracks. Throws [ExportUnavailable]
/// when there is nothing sensible to export.
ExportRequest buildExportRequest(
  ProjectManifest m,
  PlaybackPlan plan, {
  ExportQuality quality = ExportQuality.full,
}) {
  if (plan.isEmpty) throw const ExportUnavailable(ExportBlocker.empty);
  final size = exportSize(m.timeline, quality);
  final fps = exportFps(m.timeline);

  if (plan.isAudioOnly) {
    final sequences = <List<ExportItem>>[
      if (!plan.muted) _items(plan.segments),
      for (final b in plan.beds) _items(b.segments),
    ]..removeWhere((s) => s.isEmpty);
    if (sequences.isEmpty) {
      throw const ExportUnavailable(ExportBlocker.nothingAudible);
    }
    return ExportRequest(
      items: List.unmodifiable(sequences.first),
      beds: List.unmodifiable(sequences.skip(1).map(List<ExportItem>.unmodifiable)),
      width: size.width,
      height: size.height,
      fps: fps,
      muted: false,
      audioOnly: true,
      fileName: exportFileName(m.name, extension: 'm4a'),
    );
  }

  final items = _items(plan.segments);
  if (items.isEmpty) throw const ExportUnavailable(ExportBlocker.nothingVisible);
  final total = _length(items);
  final beds = <List<ExportItem>>[];
  for (final b in plan.beds) {
    final cut = _items(_cutSegments(b.segments, total));
    if (cut.isNotEmpty) beds.add(List.unmodifiable(cut));
  }

  return ExportRequest(
    items: List.unmodifiable(items),
    beds: List.unmodifiable(beds),
    width: size.width,
    height: size.height,
    fps: fps,
    muted: plan.muted,
    fileName: exportFileName(m.name),
    videoBitrateBps: switch (m.exportSettings.videoBitrateKbps) {
      final int k when k > 0 => k * 1000,
      _ => null,
    },
  );
}

/// Export items for a gap-free segment list: gaps merged, slivers under
/// [minExportSegmentUs] folded into the next gap, trailing gaps dropped.
/// Returns an empty list when nothing but gaps remains.
List<ExportItem> _items(List<PlaybackSegment> segments) {
  final items = <ExportItem>[];
  var carry = 0; // dropped slivers, added to the next gap so timing holds
  for (final s in segments) {
    final d = s.durationUs;
    switch (s.kind) {
      case SegmentKind.video when d >= minExportSegmentUs:
        items.add(ExportItem.video(s.path!, s.sourceInUs, d));
      case SegmentKind.audio when d >= minExportSegmentUs:
        items.add(ExportItem.audio(s.path!, s.sourceInUs, d));
      case SegmentKind.image when d >= minExportSegmentUs:
        items.add(ExportItem.image(s.path!, d));
      case SegmentKind.gap:
        final total = d + carry;
        carry = 0;
        if (total < minExportSegmentUs) {
          carry = total;
        } else if (items.isNotEmpty && items.last.kind == 'gap') {
          items[items.length - 1] =
              ExportItem.gap(items.last.durationUs + total);
        } else {
          items.add(ExportItem.gap(total));
        }
      default:
        carry += d;
    }
  }
  // A trailing gap is padding nobody wants at the end of a file.
  while (items.isNotEmpty && items.last.kind == 'gap') {
    items.removeLast();
  }
  return items;
}

List<PlaybackSegment> _cutSegments(List<PlaybackSegment> segs, int endUs) => [
      for (final s in segs)
        if (s.timelineStartUs < endUs)
          s.timelineEndUs <= endUs
              ? s
              : PlaybackSegment(
                  kind: s.kind,
                  timelineStartUs: s.timelineStartUs,
                  durationUs: endUs - s.timelineStartUs,
                  path: s.path,
                  sourceInUs: s.sourceInUs,
                  assetId: s.assetId,
                ),
    ];
