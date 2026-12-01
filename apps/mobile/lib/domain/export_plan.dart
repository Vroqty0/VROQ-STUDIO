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

  /// Only audio clips (Phase 2d exports one video track).
  audioOnly,

  /// Every segment is a gap or a missing file: the result would be black.
  nothingVisible,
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

  /// A still image shown for [durationUs].
  const ExportItem.image(String path, int durationUs)
      : this._('image', durationUs, path, 0);

  /// Black (and silent) for [durationUs].
  const ExportItem.gap(int durationUs) : this._('gap', durationUs, null, 0);

  final String kind;
  final int durationUs;
  final String? path;
  final int startUs;

  Map<String, Object?> toChannel() => {
        'kind': kind,
        'durationUs': durationUs,
        if (path != null) 'path': path,
        if (kind == 'video') 'startUs': startUs,
        if (kind == 'video') 'endUs': startUs + durationUs,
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

/// Everything the native exporter needs for one MP4.
class ExportRequest {
  const ExportRequest({
    required this.items,
    required this.width,
    required this.height,
    required this.fps,
    required this.muted,
    required this.fileName,
    this.videoBitrateBps,
  });

  final List<ExportItem> items;
  final int width;
  final int height;
  final int fps;

  /// Whether the exported file has no sound (the track is muted).
  final bool muted;

  /// Suggested file name, e.g. `My project.mp4`.
  final String fileName;

  /// From the project's export settings; null lets the exporter pick
  /// (about 0.1 bit per pixel per frame).
  final int? videoBitrateBps;

  int get durationUs => items.fold(0, (sum, i) => sum + i.durationUs);

  Map<String, Object?> toChannel() => {
        'items': [for (final i in items) i.toChannel()],
        'width': width,
        'height': height,
        'fps': fps,
        'muted': muted,
        'fileName': fileName,
        if (videoBitrateBps != null) 'videoBitrateBps': videoBitrateBps,
      };
}

/// File name from a project name: no path separators or control
/// characters, at most 60 characters, never empty.
String exportFileName(String projectName) {
  var n = projectName
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
      .trim();
  while (n.startsWith('.')) {
    n = n.substring(1);
  }
  if (n.length > 60) n = n.substring(0, 60).trim();
  if (n.isEmpty) n = 'VROQ';
  return '$n.mp4';
}

/// Turns the preview plan (one track, gap-free) into an export request.
///
/// Exports exactly what the preview plays: the first visible video track,
/// cut and ordered the same way. Throws [ExportUnavailable] when there is
/// nothing sensible to export.
ExportRequest buildExportRequest(
  ProjectManifest m,
  PlaybackPlan plan, {
  ExportQuality quality = ExportQuality.full,
}) {
  if (plan.isEmpty) throw const ExportUnavailable(ExportBlocker.empty);
  if (plan.segments.any((s) => s.kind == SegmentKind.audio)) {
    throw const ExportUnavailable(ExportBlocker.audioOnly);
  }

  final items = <ExportItem>[];
  var carry = 0; // dropped slivers, added to the next gap so timing holds
  for (final s in plan.segments) {
    final d = s.durationUs;
    switch (s.kind) {
      case SegmentKind.video when d >= minExportSegmentUs:
        items.add(ExportItem.video(s.path!, s.sourceInUs, d));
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
  // A trailing gap is black padding nobody wants at the end of a video.
  while (items.isNotEmpty && items.last.kind == 'gap') {
    items.removeLast();
  }
  if (items.isEmpty) throw const ExportUnavailable(ExportBlocker.nothingVisible);

  final size = exportSize(m.timeline, quality);
  return ExportRequest(
    items: List.unmodifiable(items),
    width: size.width,
    height: size.height,
    fps: exportFps(m.timeline),
    muted: plan.muted,
    fileName: exportFileName(m.name),
    videoBitrateBps: switch (m.exportSettings.videoBitrateKbps) {
      final int k when k > 0 => k * 1000,
      _ => null,
    },
  );
}
