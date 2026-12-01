import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart' hide Clip;
import 'package:flutter/services.dart';
import 'package:project_format/project_format.dart';

import '../../app/services.dart';
import '../../core/format.dart';
import '../../data/export_history_repository.dart';
import '../../domain/export_plan.dart';
import '../../domain/playback_plan.dart';
import '../../l10n/strings.dart';
import '../../platform/export_bridge.dart';
import '../common/project_actions.dart';

/// Export flow: pick a size → progress (cancellable) → save or share.
/// Exports the current draft, unsaved edits included (what the preview
/// shows is what ends up in the file).
Future<void> showExportFlow(
  BuildContext context, {
  required ProjectManifest draft,
  required PlaybackPlan plan,
}) async {
  final s = S.of(context);
  final exporter = ServicesScope.of(context).exporter;
  if (!exporter.isSupported) {
    showMessage(context, s.t('export.unsupported'));
    return;
  }

  final ExportRequest full;
  final ExportRequest hd;
  try {
    full = buildExportRequest(draft, plan);
    hd = buildExportRequest(draft, plan, quality: ExportQuality.hd720);
  } on ExportUnavailable catch (e) {
    showMessage(context, s.t('export.blocked.${e.reason.name}'));
    return;
  }

  final request = await showModalBottomSheet<ExportRequest>(
    context: context,
    showDragHandle: true,
    builder: (_) => _OptionsSheet(full: full, hd: hd),
  );
  if (request == null || !context.mounted) return;

  // Earlier exports were offered for saving already; free the space.
  try {
    await exporter.clearCache();
  } catch (_) {}
  if (!context.mounted) return;

  final history = ServicesScope.of(context).exportHistory;
  final outcome = await showDialog<Object>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ProgressDialog(exporter: exporter, request: request),
  );
  if (outcome != null) {
    try {
      await history.record(
        projectId: draft.id,
        fileName: switch (outcome) {
          ExportedFile f => f.path.split('/').last,
          _ => request.fileName,
        },
        preset: request.audioOnly
            ? 'm4a'
            : 'mp4 ${request.width}x${request.height}',
        status: switch (outcome) {
          ExportedFile _ => ExportStatus.done,
          PlatformException(code: 'cancelled') => ExportStatus.cancelled,
          _ => ExportStatus.failed,
        },
      );
    } catch (_) {
      // The log is a convenience; never let it break the export flow.
    }
  }
  if (!context.mounted) return;

  switch (outcome) {
    case ExportedFile file:
      await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (_) =>
            _DoneSheet(exporter: exporter, file: file, fileName: request.fileName),
      );
    case PlatformException(code: 'cancelled'):
      showMessage(context, s.t('export.cancelled'));
    case final Object error:
      showMessage(context, exportErrorText(s, error));
    case null:
      break;
  }
}

/// User-facing text for an export failure.
String exportErrorText(S s, Object error) {
  if (error is PlatformException) {
    return switch (error.code) {
      'no_space' => s.t('export.err.space'),
      'missing' => s.t('export.err.missing', {'e': error.message ?? ''}),
      'unsupported' => s.t('export.err.unsupported', {'e': error.message ?? ''}),
      'busy' => s.t('export.err.busy'),
      'export' => s.t('export.err.encode', {'e': error.message ?? error.code}),
      _ => s.t('export.err.other', {'e': error.message ?? error.code}),
    };
  }
  return s.t('export.err.other', {'e': '$error'});
}

class _OptionsSheet extends StatefulWidget {
  const _OptionsSheet({required this.full, required this.hd});

  final ExportRequest full;
  final ExportRequest hd;

  @override
  State<_OptionsSheet> createState() => _OptionsSheetState();
}

class _OptionsSheetState extends State<_OptionsSheet> {
  late ExportRequest _choice = widget.full;

  bool get _sameSize =>
      widget.full.width == widget.hd.width &&
      widget.full.height == widget.hd.height;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final r = _choice;
    const note = TextStyle(color: VroqColors.grey, fontSize: 12);
    Widget chip(ExportRequest req, String label) => ChoiceChip(
          label: Text('$label · ${req.width}×${req.height}'),
          selected: identical(_choice, req),
          onSelected: (_) => setState(() => _choice = req),
        );
    final tracksHeard = (r.audioOnly || !r.muted ? 1 : 0) + r.beds.length;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            VroqSpacing.lg, 0, VroqSpacing.lg, VroqSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(s.t('export.title'),
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: VroqSpacing.md),
            if (!r.audioOnly) ...[
              Text(s.t('export.size'),
                  style: const TextStyle(color: VroqColors.textSecondary)),
              const SizedBox(height: VroqSpacing.sm),
              Wrap(
                spacing: VroqSpacing.sm,
                runSpacing: VroqSpacing.sm,
                children: [
                  chip(widget.full, s.t('export.full')),
                  if (!_sameSize) chip(widget.hd, '720p'),
                ],
              ),
              const SizedBox(height: VroqSpacing.md),
            ],
            Text(
              r.audioOnly
                  ? s.t('export.summaryAudio', {
                      'd': formatDurationUs(r.durationUs),
                      'name': r.fileName,
                    })
                  : s.t('export.summary', {
                      'd': formatDurationUs(r.durationUs),
                      'fps': '${r.fps}',
                      'name': r.fileName,
                    }),
              style: const TextStyle(color: VroqColors.textSecondary),
            ),
            const SizedBox(height: VroqSpacing.xs),
            if (r.audioOnly)
              Text(s.t('export.audioOnly'), style: note)
            else
              Text(s.t('export.picture'), style: note),
            if (r.hasSound)
              Text(s.t('export.sound', {'n': '$tracksHeard'}), style: note)
            else
              Text(s.t('export.mutedNote'), style: note),
            const SizedBox(height: VroqSpacing.lg),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => Navigator.pop(context, _choice),
                icon: Icon(r.audioOnly
                    ? Icons.audiotrack_outlined
                    : Icons.movie_creation_outlined),
                label: Text(s.t('export.start')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Runs the export; pops with an [ExportedFile] or the error.
class _ProgressDialog extends StatefulWidget {
  const _ProgressDialog({required this.exporter, required this.request});

  final ExportBridge exporter;
  final ExportRequest request;

  @override
  State<_ProgressDialog> createState() => _ProgressDialogState();
}

class _ProgressDialogState extends State<_ProgressDialog> {
  double? _progress;
  bool _cancelling = false;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    Object outcome;
    try {
      outcome = await widget.exporter.export(
        widget.request,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
    } catch (e) {
      outcome = e;
    }
    if (mounted) Navigator.pop(context, outcome);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final p = _progress;
    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(s.t('export.running')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LinearProgressIndicator(value: p),
            const SizedBox(height: VroqSpacing.sm),
            Text(p == null ? s.t('export.preparing') : '${(p * 100).round()}%',
                style: const TextStyle(color: VroqColors.textSecondary)),
            const SizedBox(height: VroqSpacing.sm),
            Text(s.t('export.keepOpen'),
                style: const TextStyle(color: VroqColors.grey, fontSize: 12)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _cancelling
                ? null
                : () {
                    setState(() => _cancelling = true);
                    widget.exporter.cancel();
                  },
            child: Text(s.t('common.cancel')),
          ),
        ],
      ),
    );
  }
}

class _DoneSheet extends StatelessWidget {
  const _DoneSheet({
    required this.exporter,
    required this.file,
    required this.fileName,
  });

  final ExportBridge exporter;
  final ExportedFile file;
  final String fileName;

  Future<void> _save(BuildContext context) async {
    final s = S.of(context);
    try {
      final ok = await exporter.saveAs(file.path, fileName);
      if (ok && context.mounted) showMessage(context, s.t('export.saved'));
    } catch (e) {
      if (context.mounted) showMessage(context, exportErrorText(s, e));
    }
  }

  Future<void> _share(BuildContext context) async {
    try {
      await exporter.share(file.path);
    } catch (e) {
      if (context.mounted) showMessage(context, exportErrorText(S.of(context), e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            VroqSpacing.lg, 0, VroqSpacing.lg, VroqSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.check_circle, color: VroqColors.success),
                const SizedBox(width: VroqSpacing.sm),
                Text(s.t('export.done'),
                    style: Theme.of(context).textTheme.titleLarge),
              ],
            ),
            const SizedBox(height: VroqSpacing.sm),
            Text(
              s.t('export.doneInfo', {
                'size': formatBytes(file.sizeBytes),
                's': (file.elapsedMs / 1000).toStringAsFixed(1),
              }),
              style: const TextStyle(color: VroqColors.textSecondary),
            ),
            const SizedBox(height: VroqSpacing.xs),
            Text(s.t('export.cacheNote'),
                style: const TextStyle(color: VroqColors.grey, fontSize: 12)),
            const SizedBox(height: VroqSpacing.lg),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _share(context),
                    icon: const Icon(Icons.share),
                    label: Text(s.t('export.share')),
                  ),
                ),
                const SizedBox(width: VroqSpacing.sm),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => _save(context),
                    icon: const Icon(Icons.save_alt),
                    label: Text(s.t('export.saveAs')),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
