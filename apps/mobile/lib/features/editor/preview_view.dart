import 'dart:io';

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';

import '../../domain/playback_plan.dart';
import '../../l10n/strings.dart';
import 'preview_controller.dart';

/// Preview frame (project aspect ratio) with the native video texture, the
/// current still image, or the poster before playback starts.
class PreviewFrame extends StatelessWidget {
  const PreviewFrame({
    super.key,
    required this.controller,
    required this.aspect,
    required this.label,
    required this.fileFor,
    this.poster,
  });

  final PreviewController controller;

  /// Project width / height.
  final double aspect;

  /// Resolution + duration shown when nothing is playing.
  final String label;

  /// Absolute file of an asset (stills are drawn by Flutter).
  final File? Function(String assetId) fileFor;
  final File? poster;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1,
      child: Container(
        color: VroqColors.charcoal,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(VroqSpacing.lg),
        child: AspectRatio(
          aspectRatio: aspect,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: VroqColors.black,
              border: Border.all(color: VroqColors.outline),
            ),
            child: ClipRect(
              child: ListenableBuilder(
                listenable: controller,
                builder: (context, _) => _content(context),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context) {
    final c = controller;
    final seg = c.currentSegment;
    final started = c.isPlaying || c.positionUs > 0;
    Widget? picture;

    if (c.showsVideo && c.textureId != null) {
      picture = _video(c);
    } else if (seg?.kind == SegmentKind.image && seg?.assetId != null) {
      final f = fileFor(seg!.assetId!);
      if (f != null) {
        picture = Image.file(
          f,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          // Decode near screen size, not the camera's full resolution.
          cacheWidth: 1080,
          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
        );
      }
    } else if (seg?.kind == SegmentKind.audio) {
      picture = const Center(
        child: Icon(Icons.graphic_eq, size: 48, color: VroqColors.grey),
      );
    }
    if (picture == null && !started && poster != null) {
      picture = Image.file(poster!,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) => const SizedBox.shrink());
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        if (picture != null) picture,
        if (!started || c.plan.isEmpty)
          Align(
            alignment:
                picture == null ? Alignment.center : Alignment.bottomCenter,
            child: Container(
              color: picture == null
                  ? null
                  : VroqColors.black.withValues(alpha: 0.6),
              padding: const EdgeInsets.all(VroqSpacing.xs),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: const TextStyle(color: VroqColors.grey),
              ),
            ),
          ),
        if (c.isBuffering)
          const Center(
            child: SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        if (c.error != null)
          Align(
            alignment: Alignment.topCenter,
            child: Container(
              color: VroqColors.black.withValues(alpha: 0.7),
              padding: const EdgeInsets.all(VroqSpacing.xs),
              child: Text(
                S.of(context).t('preview.error', {'e': c.error!}),
                textAlign: TextAlign.center,
                style: const TextStyle(color: VroqColors.red, fontSize: 12),
              ),
            ),
          ),
      ],
    );
  }

  /// Fits the video inside the frame keeping its own aspect ratio; applies
  /// the rotation the platform did not apply to the texture.
  static Widget _video(PreviewController c) {
    final w = c.videoWidth.toDouble();
    final h = c.videoHeight.toDouble();
    final quarter = c.handlesRotation ? 0 : (c.rotation ~/ 90) % 4;
    final texture = Texture(textureId: c.textureId!);
    final Widget body = quarter == 0
        ? AspectRatio(aspectRatio: w / h, child: texture)
        : AspectRatio(
            aspectRatio: quarter.isOdd ? h / w : w / h,
            child: RotatedBox(
              quarterTurns: quarter,
              child: AspectRatio(aspectRatio: w / h, child: texture),
            ),
          );
    return Center(child: body);
  }
}

/// Play/pause, scrubber and timecode under the preview.
class TransportBar extends StatelessWidget {
  const TransportBar({
    super.key,
    required this.controller,
    required this.formatUs,
  });

  final PreviewController controller;
  final String Function(int us) formatUs;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final c = controller;
        final total = c.durationUs;
        final enabled = c.isReady && total > 0;
        final pos = c.positionUs.clamp(0, total);
        return Row(
          children: [
            IconButton(
              tooltip: s.t(c.isPlaying ? 'preview.pause' : 'preview.play'),
              onPressed: enabled ? c.toggle : null,
              icon: Icon(c.isPlaying ? Icons.pause : Icons.play_arrow),
            ),
            Expanded(
              child: Slider(
                value: total > 0 ? pos.toDouble() : 0,
                max: total > 0 ? total.toDouble() : 1,
                onChangeStart: enabled ? (_) => c.beginScrub() : null,
                onChanged: enabled
                    ? (v) => c.seek(v.round(), fast: true)
                    : null,
                onChangeEnd: enabled ? (v) => c.endScrub(v.round()) : null,
              ),
            ),
            Text(
              '${formatUs(pos)} / ${formatUs(total)}',
              style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11,
                  color: VroqColors.textSecondary),
            ),
          ],
        );
      },
    );
  }
}
