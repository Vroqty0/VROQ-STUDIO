import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui show Clip;

import 'package:design_system/design_system.dart';
// Flutter's Clip (clip behaviour) would clash with the timeline Clip.
import 'package:flutter/material.dart' hide Clip;
import 'package:project_format/project_format.dart';

import '../../core/format.dart';
import '../../domain/timeline_ops.dart';
import '../../l10n/strings.dart';
import '../../platform/media_bridge.dart' show waveformPeaksPerSecond;
import 'preview_controller.dart';

/// Touch timeline: the playhead stays in the middle and the tracks slide
/// under it. One finger scrubs, two fingers zoom, a tap selects a clip and
/// the handles of the selected clip trim it.
class TimelineView extends StatefulWidget {
  const TimelineView({
    super.key,
    required this.draft,
    required this.controller,
    required this.selectedClipId,
    required this.onSelect,
    required this.onTrimStart,
    required this.onTrimUpdate,
    required this.onTrimEnd,
    required this.thumbFor,
    required this.assetName,
    this.peaksFor,
  });

  final ProjectManifest draft;
  final PreviewController controller;
  final String? selectedClipId;

  /// (trackId, clipId); both null clears the selection.
  final void Function(String? trackId, String? clipId) onSelect;
  final void Function(String trackId, String clipId, TrimEdge edge)
      onTrimStart;

  /// Raw (unsnapped) drag distance since the trim started, in µs.
  final void Function(int deltaUs) onTrimUpdate;
  final VoidCallback onTrimEnd;
  final File? Function(String assetId) thumbFor;
  final String Function(String assetId) assetName;

  /// Audio peaks of an asset (null while missing or being built).
  final Uint8List? Function(String assetId)? peaksFor;

  static const double rulerHeight = 20;
  static const double rowGap = 4;
  static const double handleWidth = 18;

  static double rowHeight(TrackKind k) => k == TrackKind.video ? 48 : 34;

  static double heightFor(List<Track> tracks) =>
      rulerHeight +
      tracks.fold<double>(0, (h, t) => h + rowHeight(t.kind) + rowGap) +
      VroqSpacing.sm;

  @override
  State<TimelineView> createState() => _TimelineViewState();
}

class _TimelineViewState extends State<TimelineView> {
  /// Zoom: pixels per second.
  double _pxPerSec = 60;
  static const double _minPxPerSec = 6;
  static const double _maxPxPerSec = 800;

  double _scaleStartPx = 60;
  bool _scrubbing = false;
  int _scrubUs = 0;

  // Trim drag state (the view freezes scrolling while a handle moves).
  String? _trimClipId;
  TrimEdge? _trimEdge;
  int _trimBaseDurUs = 0;
  int _frozenUs = 0;
  double _trimDx = 0;

  double get _pxPerUs => _pxPerSec / 1000000;

  int get _positionUs =>
      _trimClipId != null ? _frozenUs : widget.controller.positionUs;

  // ---- scrub / zoom -------------------------------------------------------

  void _onScaleStart(ScaleStartDetails d) {
    _scaleStartPx = _pxPerSec;
    _scrubbing = false;
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    if (_trimClipId != null) return;
    if (d.pointerCount >= 2) {
      setState(() {
        _pxPerSec =
            (_scaleStartPx * d.horizontalScale).clamp(_minPxPerSec, _maxPxPerSec);
      });
      return;
    }
    final c = widget.controller;
    if (c.durationUs <= 0) return;
    if (!_scrubbing) {
      _scrubbing = true;
      _scrubUs = c.positionUs;
      c.pause();
      c.beginScrub();
    }
    final deltaUs = (-d.focalPointDelta.dx / _pxPerUs).round();
    _scrubUs = (_scrubUs + deltaUs).clamp(0, c.durationUs);
    c.seek(_scrubUs, fast: true);
  }

  void _onScaleEnd(ScaleEndDetails d) {
    if (_scrubbing) {
      _scrubbing = false;
      widget.controller.endScrub(_scrubUs);
    }
  }

  // ---- trim ---------------------------------------------------------------

  void _trimStart(Track t, Clip c, TrimEdge edge) {
    setState(() {
      _trimClipId = c.id;
      _trimEdge = edge;
      _trimBaseDurUs = c.durationUs;
      _frozenUs = widget.controller.positionUs;
      _trimDx = 0;
    });
    widget.onTrimStart(t.id, c.id, edge);
  }

  void _trimMove(DragUpdateDetails d) {
    if (_trimClipId == null) return;
    _trimDx += d.delta.dx;
    widget.onTrimUpdate((_trimDx / _pxPerUs).round());
  }

  void _trimFinish() {
    if (_trimClipId == null) return;
    setState(() {
      _trimClipId = null;
      _trimEdge = null;
    });
    widget.onTrimEnd();
  }

  // ---- build --------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final tracks = widget.draft.tracks;
    return SizedBox(
      height: TimelineView.heightFor(tracks),
      child: LayoutBuilder(
        builder: (context, box) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onSelect(null, null),
          onScaleStart: _onScaleStart,
          onScaleUpdate: _onScaleUpdate,
          onScaleEnd: _onScaleEnd,
          child: ColoredBox(
            color: VroqColors.charcoal,
            child: ClipRect(
              child: ListenableBuilder(
                listenable: widget.controller,
                builder: (context, _) => _content(context, box.maxWidth),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, double width) {
    final pos = _positionUs;
    final k = _pxPerUs;
    final center = width / 2;
    double x(int us) => center + (us - pos) * k;

    final children = <Widget>[
      Positioned(
        left: 0,
        right: 0,
        top: 0,
        height: TimelineView.rulerHeight,
        child: CustomPaint(
          painter: _RulerPainter(
            positionUs: pos,
            pxPerUs: k,
            endUs: widget.draft.durationUs,
          ),
        ),
      ),
    ];

    final handles = <Widget>[];
    var y = TimelineView.rulerHeight;
    for (final t in widget.draft.tracks) {
      final h = TimelineView.rowHeight(t.kind);
      // While the start of a clip is trimmed the track is drawn shifted by
      // the trimmed amount so the handle follows the finger; the gap closes
      // when the finger lifts (ripple).
      var shiftUs = 0;
      int? shiftFromUs;
      if (_trimEdge == TrimEdge.start) {
        final c = t.clips.where((c) => c.id == _trimClipId).firstOrNull;
        if (c != null) {
          shiftUs = _trimBaseDurUs - c.durationUs;
          shiftFromUs = c.startUs;
        }
      }
      children.add(Positioned(
        left: 0,
        right: 0,
        top: y,
        height: h,
        child: const ColoredBox(color: VroqColors.black),
      ));
      for (final c in t.clips) {
        final s = shiftFromUs != null && c.startUs >= shiftFromUs ? shiftUs : 0;
        final left = x(c.startUs + s);
        final right = x(c.endUs + s);
        if (right < -TimelineView.handleWidth ||
            left > width + TimelineView.handleWidth) {
          continue;
        }
        final selected = c.id == widget.selectedClipId;
        children.add(_clipBlock(t, c, left, right, y, h, width, selected));
        if (selected && !t.locked) {
          handles.add(_handle(t, c, TrimEdge.start, left, y, h));
          handles.add(_handle(t, c, TrimEdge.end, right, y, h));
        }
      }
      y += h + TimelineView.rowGap;
    }

    if (widget.draft.durationUs == 0) {
      children.add(Positioned.fill(
        top: TimelineView.rulerHeight,
        child: Center(
          child: Text(
            S.of(context).t('timeline.empty'),
            style: const TextStyle(color: VroqColors.grey, fontSize: 12),
          ),
        ),
      ));
    }

    children.addAll(handles);
    // Playhead.
    children.add(Positioned(
      left: center - 1,
      top: 0,
      bottom: 0,
      width: 2,
      child: const IgnorePointer(child: ColoredBox(color: VroqColors.red)),
    ));
    children.add(Positioned(
      left: center - 5,
      top: 0,
      child: IgnorePointer(
        child: CustomPaint(size: const Size(10, 8), painter: _HeadPainter()),
      ),
    ));
    return Stack(children: children);
  }

  Widget _clipBlock(Track t, Clip c, double left, double right, double top,
      double h, double width, bool selected) {
    // Only the visible part is laid out; very long clips stay cheap.
    final visL = math.max(left, -4.0);
    final visR = math.min(right, width + 4);
    final dim = t.hidden || t.muted;
    final isVideo = t.kind == TrackKind.video;
    final thumb = isVideo ? widget.thumbFor(c.assetId) : null;
    final base = isVideo ? VroqColors.surfaceHigh : const Color(0xFF1E3A2B);

    final inner = <Widget>[];
    final peaks = isVideo ? null : widget.peaksFor?.call(c.assetId);
    if (peaks != null && peaks.isNotEmpty) {
      inner.add(Positioned.fill(
        child: CustomPaint(
          painter: _WavePainter(
            peaks: peaks,
            sourceInUs: c.sourceInUs,
            durationUs: c.durationUs,
            clipWidth: right - left,
            offsetX: visL - left,
          ),
        ),
      ));
    }
    if (thumb != null) {
      final tileW = h * 0.9;
      final first = math.max(0, ((visL - left) / tileW).floor());
      final last = ((visR - left) / tileW).ceil();
      final provider = ResizeImage(FileImage(thumb), height: (h * 2).round());
      for (var i = first; i < last; i++) {
        inner.add(Positioned(
          left: left + i * tileW - visL,
          top: 0,
          width: tileW,
          height: h,
          child: Image(
            image: provider,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          ),
        ));
      }
    }
    inner.add(Positioned(
      left: 4,
      right: 4,
      bottom: 2,
      child: Text(
        '${widget.assetName(c.assetId)} · ${formatDurationUs(c.durationUs, tenths: true)}',
        maxLines: 1,
        overflow: TextOverflow.clip,
        style: const TextStyle(
          fontSize: 10,
          color: VroqColors.textPrimary,
          shadows: [Shadow(blurRadius: 3, color: VroqColors.black)],
        ),
      ),
    ));

    return Positioned(
      left: visL,
      top: top,
      width: math.max(1, visR - visL),
      height: h,
      child: GestureDetector(
        onTap: () => widget.onSelect(t.id, c.id),
        child: Opacity(
          opacity: dim ? 0.45 : 1,
          child: Container(
            foregroundDecoration: BoxDecoration(
              borderRadius: BorderRadius.circular(4),
              border: Border.all(
                color: selected ? VroqColors.red : VroqColors.outline,
                width: selected ? 2 : 1,
              ),
            ),
            decoration: BoxDecoration(
              color: base,
              borderRadius: BorderRadius.circular(4),
            ),
            clipBehavior: ui.Clip.antiAlias,
            child: Stack(children: inner),
          ),
        ),
      ),
    );
  }

  Widget _handle(Track t, Clip c, TrimEdge edge, double atX, double top,
      double h) {
    const w = TimelineView.handleWidth;
    return Positioned(
      // Handles sit just outside the clip so short clips stay grabbable.
      left: edge == TrimEdge.start ? atX - w : atX,
      top: top,
      width: w,
      height: h,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) => _trimStart(t, c, edge),
        onHorizontalDragUpdate: _trimMove,
        onHorizontalDragEnd: (_) => _trimFinish(),
        onHorizontalDragCancel: _trimFinish,
        child: Container(
          decoration: BoxDecoration(
            color: VroqColors.red,
            borderRadius: edge == TrimEdge.start
                ? const BorderRadius.horizontal(left: Radius.circular(4))
                : const BorderRadius.horizontal(right: Radius.circular(4)),
          ),
          alignment: Alignment.center,
          child: Icon(
            edge == TrimEdge.start ? Icons.chevron_left : Icons.chevron_right,
            size: 16,
            color: VroqColors.textPrimary,
          ),
        ),
      ),
    );
  }
}

class _RulerPainter extends CustomPainter {
  _RulerPainter({
    required this.positionUs,
    required this.pxPerUs,
    required this.endUs,
  });

  final int positionUs;
  final double pxPerUs;
  final int endUs;

  static const _stepsSec = [0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1800];

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.width / 2;
    final pxPerSec = pxPerUs * 1000000;
    final step = _stepsSec.firstWhere((s) => s * pxPerSec >= 70,
        orElse: () => _stepsSec.last);
    final stepUs = (step * 1000000).round();
    final tick = Paint()
      ..color = VroqColors.grey
      ..strokeWidth = 1;
    final minor = Paint()
      ..color = VroqColors.outline
      ..strokeWidth = 1;

    final firstUs = positionUs - (center / pxPerUs).round();
    final lastUs = positionUs + (center / pxPerUs).round();
    var t = math.max(0, (firstUs / stepUs).floor()) * stepUs;
    final end = math.min(lastUs, endUs + stepUs);
    while (t <= end) {
      final x = center + (t - positionUs) * pxPerUs;
      canvas.drawLine(Offset(x, size.height - 7), Offset(x, size.height), tick);
      final half = x + stepUs / 2 * pxPerUs;
      canvas.drawLine(
          Offset(half, size.height - 3), Offset(half, size.height), minor);
      final tp = TextPainter(
        text: TextSpan(
          text: formatDurationUs(t, tenths: step < 1),
          style: const TextStyle(fontSize: 9, color: VroqColors.grey),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(x + 3, 1));
      t += stepUs;
    }
  }

  @override
  bool shouldRepaint(_RulerPainter old) =>
      old.positionUs != positionUs ||
      old.pxPerUs != pxPerUs ||
      old.endUs != endUs;
}

/// Audio clip waveform: for every pixel column the loudest peak it covers,
/// drawn symmetric around the middle (square-root scale so quiet parts
/// stay visible). The bottom 12 px are left for the clip label.
class _WavePainter extends CustomPainter {
  _WavePainter({
    required this.peaks,
    required this.sourceInUs,
    required this.durationUs,
    required this.clipWidth,
    required this.offsetX,
  });

  final Uint8List peaks;
  final int sourceInUs;
  final int durationUs;

  /// Width of the whole clip (it may extend beyond the painted part).
  final double clipWidth;

  /// Distance from the clip's left edge to the painted area's left edge.
  final double offsetX;

  @override
  void paint(Canvas canvas, Size size) {
    if (clipWidth <= 0 || durationUs <= 0) return;
    final mid = (size.height - 12) / 2;
    final amp = mid - 1;
    if (amp <= 1) return;
    final usPerPx = durationUs / clipWidth;
    const perUs = waveformPeaksPerSecond / 1e6;
    final paint = Paint()
      ..color = const Color(0xFF4FD18B)
      ..strokeWidth = 1;
    for (var x = 0; x < size.width; x++) {
      final t0 = sourceInUs + (x + offsetX) * usPerPx;
      var i0 = (t0 * perUs).floor();
      var i1 = ((t0 + usPerPx) * perUs).ceil();
      if (i0 >= peaks.length) break;
      if (i0 < 0) i0 = 0;
      if (i1 > peaks.length) i1 = peaks.length;
      if (i1 <= i0) i1 = i0 + 1;
      var m = 0;
      for (var i = i0; i < i1; i++) {
        if (peaks[i] > m) m = peaks[i];
      }
      if (m == 0) continue;
      final h = math.sqrt(m / 255) * amp;
      canvas.drawLine(
          Offset(x + 0.5, mid - h), Offset(x + 0.5, mid + h), paint);
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) =>
      !identical(old.peaks, peaks) ||
      old.sourceInUs != sourceInUs ||
      old.durationUs != durationUs ||
      old.clipWidth != clipWidth ||
      old.offsetX != offsetX;
}

class _HeadPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width / 2, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = VroqColors.red);
  }

  @override
  bool shouldRepaint(_HeadPainter old) => false;
}
