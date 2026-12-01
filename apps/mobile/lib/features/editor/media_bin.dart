import 'dart:io';

import 'package:design_system/design_system.dart';
// Flutter's Clip (clip behaviour) would clash with the timeline Clip.
import 'package:flutter/material.dart' hide Clip;
import 'package:project_format/project_format.dart';

import '../../app/services.dart';
import '../../core/format.dart';
import '../../domain/media_import_service.dart';
import '../../domain/timeline_ops.dart';
import '../../l10n/strings.dart';
import '../common/project_actions.dart';

/// The project's imported media: import button, progress, thumbnails and a
/// details sheet per asset.
class MediaBin extends StatefulWidget {
  const MediaBin({
    super.key,
    required this.draft,
    required this.onSaved,
    required this.onAddToTimeline,
  });

  /// Current (possibly unsaved) project state from the editor.
  final ProjectManifest draft;

  /// Called with the saved manifest after an import or removal.
  final ValueChanged<ProjectManifest> onSaved;
  final ValueChanged<AssetRef> onAddToTimeline;

  @override
  State<MediaBin> createState() => _MediaBinState();
}

class _MediaBinState extends State<MediaBin> {
  Future<void> _import() async {
    final s = S.of(context);
    final media = ServicesScope.of(context).media;
    try {
      final r = await media.pickAndImport(widget.draft);
      if (r == null || !mounted) return;
      final (report, saved) = r;
      if (report.added.isNotEmpty) widget.onSaved(saved);
      showMessage(context, _summary(s, report));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  static String _summary(S s, ImportReport r) {
    final parts = <String>[
      if (r.added.isNotEmpty)
        s.t('media.resultAdded', {'n': '${r.added.length}'}),
      if (r.duplicates.isNotEmpty)
        s.t('media.resultDuplicates', {'n': '${r.duplicates.length}'}),
      if (r.failed.isNotEmpty)
        s.t('media.resultFailed', {
          'n': '${r.failed.length}',
          'reasons': r.failed.values
              .toSet()
              .map((c) => s.t('media.err.$c'))
              .join(', '),
        }),
    ];
    return parts.join(' · ');
  }

  Future<void> _remove(AssetRef a) async {
    final s = S.of(context);
    final media = ServicesScope.of(context).media;
    final n = clipsUsing(widget.draft, a.id);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: VroqColors.surface,
        title: Text(s.t('media.removeTitle')),
        content: Text(
            s.t('media.removeMsg', {'name': a.displayName, 'n': '$n'})),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.t('common.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.t('common.delete')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final saved = await media.removeAsset(widget.draft, a.id);
      if (!mounted) return;
      widget.onSaved(saved);
      showMessage(context, s.t('media.removed'));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  void _openDetails(AssetRef a, File thumb) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: VroqColors.surface,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => _AssetSheet(
        asset: a,
        thumb: thumb,
        clipCount: clipsUsing(widget.draft, a.id),
        onAdd: () {
          Navigator.pop(ctx);
          widget.onAddToTimeline(a);
        },
        onRemove: () {
          Navigator.pop(ctx);
          _remove(a);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final services = ServicesScope.of(context);
    final media = services.media;
    final store = services.projects.store;
    final assets = widget.draft.assets
        .where((a) =>
            a.kind == AssetKind.video ||
            a.kind == AssetKind.audio ||
            a.kind == AssetKind.image)
        .toList();

    return ListenableBuilder(
      listenable: media,
      builder: (context, _) {
        final progress = media.progress;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!media.bridge.isSupported)
              VroqPanel(
                child: Text(s.t('media.unsupported'),
                    style: const TextStyle(color: VroqColors.textSecondary)),
              )
            else
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  onPressed: media.running ? null : _import,
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  label: Text(s.t('media.import')),
                ),
              ),
            if (progress != null) ...[
              const SizedBox(height: VroqSpacing.sm),
              VroqPanel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.t('media.progress', {
                        'i': '${progress.index}',
                        'n': '${progress.count}',
                        'name': progress.name,
                      }),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: VroqSpacing.sm),
                    LinearProgressIndicator(
                      value: progress.hashing ? null : progress.fraction,
                      color: VroqColors.red,
                      backgroundColor: VroqColors.outline,
                    ),
                    const SizedBox(height: VroqSpacing.xs),
                    Text(
                      progress.hashing
                          ? s.t('media.hashing')
                          : progress.total > 0
                              ? '${formatBytes(progress.bytes)} / ${formatBytes(progress.total)}'
                              : formatBytes(progress.bytes),
                      style: const TextStyle(
                          color: VroqColors.grey, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: VroqSpacing.sm),
            if (assets.isEmpty && progress == null)
              Text(s.t('media.empty'),
                  style: const TextStyle(color: VroqColors.textSecondary))
            else if (assets.isNotEmpty)
              SizedBox(
                height: 132,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: assets.length,
                  separatorBuilder: (_, __) =>
                      const SizedBox(width: VroqSpacing.sm),
                  itemBuilder: (context, i) {
                    final a = assets[i];
                    final thumb = store.thumbnailFile(widget.draft.id, a.id);
                    return _AssetTile(
                      asset: a,
                      thumb: thumb,
                      onTap: () => _openDetails(a, thumb),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}

IconData _kindIcon(AssetKind k) => switch (k) {
      AssetKind.video => Icons.movie_outlined,
      AssetKind.audio => Icons.music_note_outlined,
      AssetKind.image => Icons.image_outlined,
      _ => Icons.insert_drive_file_outlined,
    };

class _Thumb extends StatelessWidget {
  const _Thumb({required this.asset, required this.file});

  final AssetRef asset;
  final File file;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      color: VroqColors.surfaceHigh,
      alignment: Alignment.center,
      child: Icon(_kindIcon(asset.kind), color: VroqColors.grey),
    );
    return Image.file(
      file,
      fit: BoxFit.cover,
      cacheWidth: 320,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => fallback,
    );
  }
}

class _AssetTile extends StatelessWidget {
  const _AssetTile({
    required this.asset,
    required this.thumb,
    required this.onTap,
  });

  final AssetRef asset;
  final File thumb;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = asset.media?.durationUs;
    return SizedBox(
      width: 112,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(VroqSpacing.radius),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(VroqSpacing.radius),
              child: SizedBox(
                width: 112,
                height: 84,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _Thumb(asset: asset, file: thumb),
                    Positioned(
                      left: 4,
                      bottom: 4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 4, vertical: 1),
                        decoration: BoxDecoration(
                          color: VroqColors.black.withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(_kindIcon(asset.kind),
                                size: 12, color: VroqColors.textPrimary),
                            if (d != null && asset.kind != AssetKind.image) ...[
                              const SizedBox(width: 3),
                              Text(formatDurationUs(d),
                                  style: const TextStyle(fontSize: 11)),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: VroqSpacing.xs),
            Text(
              asset.displayName,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

class _AssetSheet extends StatelessWidget {
  const _AssetSheet({
    required this.asset,
    required this.thumb,
    required this.clipCount,
    required this.onAdd,
    required this.onRemove,
  });

  final AssetRef asset;
  final File thumb;
  final int clipCount;
  final VoidCallback onAdd;
  final VoidCallback onRemove;

  static String _codec(String mime) {
    const known = {
      'video/avc': 'H.264',
      'video/hevc': 'H.265 / HEVC',
      'video/x-vnd.on2.vp8': 'VP8',
      'video/x-vnd.on2.vp9': 'VP9',
      'video/av01': 'AV1',
      'video/mp4v-es': 'MPEG-4',
      'audio/mp4a-latm': 'AAC',
      'audio/mpeg': 'MP3',
      'audio/opus': 'Opus',
      'audio/vorbis': 'Vorbis',
      'audio/flac': 'FLAC',
      'audio/raw': 'PCM',
    };
    return known[mime] ?? mime;
  }

  static String _fps(double f) =>
      f == f.roundToDouble() ? f.toStringAsFixed(0) : f.toStringAsFixed(2);

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final m = asset.media;
    final rows = <(String, String)>[
      (s.t('media.type'), s.t('media.kind.${asset.kind.name}')),
      if (m != null) ...[
        if (m.durationUs != null && asset.kind != AssetKind.image)
          (s.t('media.duration'), formatDurationUs(m.durationUs!)),
        if (m.displayWidth != null && m.displayHeight != null)
          (s.t('media.resolution'), '${m.displayWidth}×${m.displayHeight}'),
        if (m.frameRate != null) (s.t('media.fps'), _fps(m.frameRate!)),
        if (m.videoCodec != null)
          (s.t('media.videoCodec'), _codec(m.videoCodec!)),
        if (m.audioCodec != null)
          (s.t('media.audioCodec'), _codec(m.audioCodec!)),
        if (m.sampleRate != null || m.channels != null)
          (
            s.t('media.audio'),
            [
              if (m.sampleRate != null) '${m.sampleRate} Hz',
              if (m.channels != null) '${m.channels} ch',
            ].join(' · '),
          ),
      ],
      if (asset.sizeBytes != null)
        (s.t('media.size'), formatBytes(asset.sizeBytes!)),
      if (m?.bitrateBps != null)
        (s.t('media.bitrate'), '${(m!.bitrateBps! / 1000).round()} kbps'),
      (s.t('media.usedBy'), s.t('media.clipCount', {'n': '$clipCount'})),
    ];

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
            VroqSpacing.lg, 0, VroqSpacing.lg, VroqSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (asset.kind != AssetKind.audio)
              ClipRRect(
                borderRadius: BorderRadius.circular(VroqSpacing.radius),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Container(
                    color: VroqColors.black,
                    child: _Thumb(asset: asset, file: thumb),
                  ),
                ),
              ),
            const SizedBox(height: VroqSpacing.md),
            Text(asset.displayName,
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: VroqSpacing.sm),
            for (final (k, v) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                        child: Text(k,
                            style: const TextStyle(color: VroqColors.grey))),
                    Flexible(child: Text(v, textAlign: TextAlign.end)),
                  ],
                ),
              ),
            if (asset.sha256 != null) ...[
              const SizedBox(height: VroqSpacing.sm),
              Text(s.t('media.sha'),
                  style: const TextStyle(color: VroqColors.grey)),
              SelectableText(
                asset.sha256!,
                style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    color: VroqColors.textSecondary),
              ),
            ],
            const SizedBox(height: VroqSpacing.lg),
            FilledButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.playlist_add),
              label: Text(s.t('media.addToTimeline')),
            ),
            const SizedBox(height: VroqSpacing.sm),
            OutlinedButton.icon(
              onPressed: onRemove,
              icon: const Icon(Icons.delete_outline),
              label: Text(s.t('media.remove')),
            ),
          ],
        ),
      ),
    );
  }
}
