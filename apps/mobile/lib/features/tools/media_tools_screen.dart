import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/services.dart';
import '../../core/format.dart';
import '../../data/export_history_repository.dart';
import '../../domain/media_tools.dart';
import '../../l10n/strings.dart';
import '../../platform/export_bridge.dart';
import '../../platform/tools_bridge.dart';
import '../common/project_actions.dart';
import '../editor/export_sheet.dart' show exportErrorText;
import '../history/export_history_screen.dart';
import 'media_info_screen.dart';
import 'youtube_screen.dart';

/// Media Tools: work on any file from the phone without a project
/// (compress, trim, merge, sound only, GIF, frame, metadata).
class MediaToolsScreen extends StatelessWidget {
  const MediaToolsScreen({super.key});

  static IconData iconFor(MediaTool t) => switch (t) {
        MediaTool.info => Icons.info_outline,
        MediaTool.compress => Icons.compress,
        MediaTool.trim => Icons.content_cut,
        MediaTool.merge => Icons.merge_type,
        MediaTool.audio => Icons.audiotrack_outlined,
        MediaTool.gif => Icons.gif_box_outlined,
        MediaTool.frame => Icons.photo_camera_outlined,
      };

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final tools = ServicesScope.of(context).tools;
    return Scaffold(
      appBar: AppBar(
        title: Text(s.t('tools.title')),
        actions: [
          IconButton(
            tooltip: s.t('history.title'),
            icon: const Icon(Icons.history),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => const ExportHistoryScreen())),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(VroqSpacing.lg),
        children: [
          Text(s.t('tools.subtitle'),
              style: const TextStyle(color: VroqColors.textSecondary)),
          const SizedBox(height: VroqSpacing.md),
          if (!tools.isSupported)
            VroqEmptyState(
              icon: Icons.build_outlined,
              title: s.t('tools.title'),
              message: s.t('tools.unsupported'),
            )
          else ...[
            Padding(
              padding: const EdgeInsets.only(bottom: VroqSpacing.sm),
              child: VroqPanel(
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => const YoutubeScreen())),
                child: Row(
                  children: [
                    const Icon(Icons.smart_display_outlined,
                        color: VroqColors.red),
                    const SizedBox(width: VroqSpacing.lg),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(s.t('tools.download'),
                              style: const TextStyle(
                                  fontSize: 16, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 2),
                          Text(s.t('tools.download.desc'),
                              style: const TextStyle(
                                  color: VroqColors.grey, fontSize: 12)),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right, color: VroqColors.grey),
                  ],
                ),
              ),
            ),
            for (final t in MediaTool.values)
              Padding(
                padding: const EdgeInsets.only(bottom: VroqSpacing.sm),
                child: VroqPanel(
                  onTap: () => _open(context, t),
                  child: Row(
                    children: [
                      Icon(iconFor(t), color: VroqColors.red),
                      const SizedBox(width: VroqSpacing.lg),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(s.t('tools.${t.name}'),
                                style: const TextStyle(
                                    fontSize: 16, fontWeight: FontWeight.w600)),
                            const SizedBox(height: 2),
                            Text(s.t('tools.${t.name}.desc'),
                                style: const TextStyle(
                                    color: VroqColors.grey, fontSize: 12)),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right, color: VroqColors.grey),
                    ],
                  ),
                ),
              ),
          ],
          const SizedBox(height: VroqSpacing.sm),
          Text(s.t('tools.formatsNote'),
              style: const TextStyle(color: VroqColors.grey, fontSize: 12)),
        ],
      ),
    );
  }

  Future<void> _open(BuildContext context, MediaTool tool) async {
    final s = S.of(context);
    final bridge = ServicesScope.of(context).tools;
    List<ToolFile> picked;
    try {
      picked = await bridge.pick(tool.mimes, multiple: tool.multiple);
    } catch (e) {
      if (context.mounted) showMessage(context, toolErrorText(s, e));
      return;
    }
    if (picked.isEmpty || !context.mounted) return;

    if (tool == MediaTool.info) {
      await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => MediaInfoScreen(media: picked.first)));
      return;
    }
    if (tool == MediaTool.merge && picked.length < 2) {
      showMessage(context, s.t('tools.err.mergeTwo'));
      return;
    }

    final ToolRequest? request;
    if (tool == MediaTool.audio) {
      request = ToolRequest.audio(picked.first.uri, picked.first.name);
    } else {
      request = await showModalBottomSheet<ToolRequest>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => _OptionsSheet(tool: tool, picked: picked),
      );
    }
    if (request == null || !context.mounted) return;
    await runToolFlow(context, request);
  }
}

/// User-facing text for a tool failure.
String toolErrorText(S s, Object error) {
  if (error is PlatformException) {
    switch (error.code) {
      case 'mixed':
        return s.t('tools.err.mixed');
      case 'no_picker':
        return s.t('tools.err.picker');
    }
  }
  if (error is ArgumentError) return s.t('tools.err.range');
  return exportErrorText(s, error);
}

/// Runs [request] with a cancellable progress dialog, logs it, then offers
/// Save / Share for the result.
Future<void> runToolFlow(BuildContext context, ToolRequest request) async {
  final s = S.of(context);
  final services = ServicesScope.of(context);
  final bridge = services.tools;
  try {
    await bridge.clearCache(); // earlier results were offered already
  } catch (_) {}
  if (!context.mounted) return;

  final outcome = await showDialog<Object>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ProgressDialog(bridge: bridge, request: request),
  );
  if (outcome != null) {
    try {
      await services.exportHistory.record(
        fileName: outcome is ExportedFile
            ? outcome.path.split('/').last
            : request.baseName,
        preset: request.historyPreset,
        status: switch (outcome) {
          ExportedFile _ => ExportStatus.done,
          PlatformException(code: 'cancelled') => ExportStatus.cancelled,
          _ => ExportStatus.failed,
        },
      );
    } catch (_) {}
  }
  if (!context.mounted) return;

  switch (outcome) {
    case ExportedFile file:
      await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (_) => _DoneSheet(bridge: bridge, file: file),
      );
    case PlatformException(code: 'cancelled'):
      showMessage(context, s.t('tools.cancelled'));
    case final Object error:
      showMessage(context, toolErrorText(s, error));
    case null:
      break;
  }
}

// ---------------------------------------------------------------- options

class _OptionsSheet extends StatefulWidget {
  const _OptionsSheet({required this.tool, required this.picked});

  final MediaTool tool;
  final List<ToolFile> picked;

  @override
  State<_OptionsSheet> createState() => _OptionsSheetState();
}

class _OptionsSheetState extends State<_OptionsSheet> {
  MediaDetails? _details;
  Object? _error;
  bool _loading = true;

  // compress
  CompressSize _size = CompressSize.p720;
  CompressQuality _quality = CompressQuality.medium;
  bool _removeAudio = false;

  // trim / gif / frame (µs)
  RangeValues _range = const RangeValues(0, 0);
  double _at = 0;
  int _gifSize = 480;
  int _gifFps = 10;

  // merge
  late final List<ToolFile> _order = [...widget.picked];

  ToolFile get _first => widget.picked.first;

  int get _durationUs => _details?.durationUs ?? 0;

  @override
  void initState() {
    super.initState();
    if (widget.tool == MediaTool.merge) {
      _loading = false;
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final d = await ServicesScope.of(context).tools.info(_first.uri);
      if (!mounted) return;
      final dur = (d.durationUs ?? 0).toDouble();
      setState(() {
        _details = d;
        _loading = false;
        _range = RangeValues(
          0,
          widget.tool == MediaTool.gif
              ? (dur < maxGifUs ? dur : 3000000.0.clamp(0, dur).toDouble())
              : dur,
        );
        _at = 0;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  ToolRequest? _build() {
    switch (widget.tool) {
      case MediaTool.compress:
        return ToolRequest.compress(_first.uri, _first.name,
            size: _size, quality: _quality, removeAudio: _removeAudio);
      case MediaTool.trim:
        return ToolRequest.trim(_first.uri, _first.name,
            startUs: _range.start.round(),
            endUs: _range.end.round(),
            durationUs: _durationUs);
      case MediaTool.merge:
        return ToolRequest.merge(
            [for (final p in _order) p.uri], _order.first.name);
      case MediaTool.gif:
        return ToolRequest.gif(_first.uri, _first.name,
            startUs: _range.start.round(),
            durationUs: (_range.end - _range.start).round(),
            size: _gifSize,
            fps: _gifFps);
      case MediaTool.frame:
        return ToolRequest.frame(_first.uri, _first.name, atUs: _at.round());
      case MediaTool.audio:
        return ToolRequest.audio(_first.uri, _first.name);
      case MediaTool.info:
        return null;
    }
  }

  void _submit() {
    try {
      Navigator.pop(context, _build());
    } on ArgumentError {
      showMessage(context, S.of(context).t('tools.err.range'));
    }
  }

  void _setRange(RangeValues v) {
    var r = v;
    if (widget.tool == MediaTool.gif && r.end - r.start > maxGifUs) {
      // Keep the GIF within the limit: move the handle that was not dragged.
      r = r.start != _range.start
          ? RangeValues(r.start, r.start + maxGifUs)
          : RangeValues(r.end - maxGifUs, r.end);
    }
    setState(() => _range = r);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    const label = TextStyle(color: VroqColors.textSecondary);
    const hint = TextStyle(color: VroqColors.grey, fontSize: 12);
    final tool = widget.tool;

    Widget body;
    if (_loading) {
      body = Padding(
        padding: const EdgeInsets.all(VroqSpacing.xl),
        child: Row(children: [
          const SizedBox(
              width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: VroqSpacing.md),
          Text(s.t('tools.loading'), style: label),
        ]),
      );
    } else if (_error != null) {
      body = Text(toolErrorText(s, _error!), style: label);
    } else {
      final d = _details;
      final dur = _durationUs.toDouble();
      final needsTime = tool == MediaTool.trim ||
          tool == MediaTool.gif ||
          tool == MediaTool.frame;
      final children = <Widget>[];
      if (d != null) {
        children.add(Text(
          [
            _first.name,
            if (d.durationUs != null) formatDurationUs(d.durationUs!),
            if (d.displayWidth != null && d.displayHeight != null)
              '${d.displayWidth}×${d.displayHeight}',
            if (_first.sizeBytes != null) formatBytes(_first.sizeBytes!),
          ].join(' · '),
          style: hint,
        ));
        children.add(const SizedBox(height: VroqSpacing.md));
      }
      if (needsTime && dur <= 0) {
        children.add(Text(s.t('tools.err.noDuration'), style: label));
      } else {
        switch (tool) {
          case MediaTool.compress:
            children.addAll([
              Text(s.t('tools.size'), style: label),
              const SizedBox(height: VroqSpacing.sm),
              Wrap(spacing: VroqSpacing.sm, runSpacing: VroqSpacing.sm, children: [
                for (final c in CompressSize.values)
                  ChoiceChip(
                    label: Text(c == CompressSize.original
                        ? s.t('tools.original')
                        : '${c.shortSide}p'),
                    selected: _size == c,
                    onSelected: (_) => setState(() => _size = c),
                  ),
              ]),
              const SizedBox(height: VroqSpacing.md),
              Text(s.t('tools.quality'), style: label),
              const SizedBox(height: VroqSpacing.sm),
              Wrap(spacing: VroqSpacing.sm, children: [
                for (final q in CompressQuality.values)
                  ChoiceChip(
                    label: Text(s.t('tools.q.${q.name}')),
                    selected: _quality == q,
                    onSelected: (_) => setState(() => _quality = q),
                  ),
              ]),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(s.t('tools.removeAudio')),
                value: _removeAudio,
                onChanged: (v) => setState(() => _removeAudio = v),
              ),
              if (estimateCompressedBytes(
                    width: d?.displayWidth,
                    height: d?.displayHeight,
                    durationUs: d?.durationUs,
                    fps: d?.frameRate ?? 30,
                    size: _size,
                    quality: _quality,
                    withAudio: !_removeAudio && (d?.hasAudio ?? true),
                  )
                  case final int bytes)
                Text(s.t('tools.estimate', {'size': formatBytes(bytes)}),
                    style: hint),
            ]);
          case MediaTool.trim || MediaTool.gif:
            children.addAll([
              Text(
                '${s.t('tools.start')} ${formatDurationUs(_range.start.round(), tenths: true)}'
                '  ·  ${s.t('tools.end')} ${formatDurationUs(_range.end.round(), tenths: true)}'
                '  ·  ${s.t('tools.length')} ${formatDurationUs((_range.end - _range.start).round(), tenths: true)}',
                style: label,
              ),
              RangeSlider(
                min: 0,
                max: dur,
                values: RangeValues(
                  _range.start.clamp(0, dur).toDouble(),
                  _range.end.clamp(0, dur).toDouble(),
                ),
                onChanged: _setRange,
              ),
              if (tool == MediaTool.gif) ...[
                Text(s.t('tools.gifLimit', {'s': '${maxGifUs ~/ 1000000}'}),
                    style: hint),
                const SizedBox(height: VroqSpacing.md),
                Text(s.t('tools.size'), style: label),
                const SizedBox(height: VroqSpacing.sm),
                Wrap(spacing: VroqSpacing.sm, children: [
                  for (final px in const [320, 480, 640])
                    ChoiceChip(
                      label: Text('$px px'),
                      selected: _gifSize == px,
                      onSelected: (_) => setState(() => _gifSize = px),
                    ),
                ]),
                const SizedBox(height: VroqSpacing.md),
                Text(s.t('tools.fps'), style: label),
                const SizedBox(height: VroqSpacing.sm),
                Wrap(spacing: VroqSpacing.sm, children: [
                  for (final f in const [8, 10, 15])
                    ChoiceChip(
                      label: Text('$f fps'),
                      selected: _gifFps == f,
                      onSelected: (_) => setState(() => _gifFps = f),
                    ),
                ]),
              ] else
                Text(s.t('tools.trimNote'), style: hint),
            ]);
          case MediaTool.frame:
            children.addAll([
              Text('${s.t('tools.at')} ${formatDurationUs(_at.round(), tenths: true)}',
                  style: label),
              Slider(
                min: 0,
                max: dur,
                value: _at.clamp(0, dur).toDouble(),
                onChanged: (v) => setState(() => _at = v),
              ),
            ]);
          case MediaTool.merge:
            children.addAll([
              Text(s.t('tools.mergeHint'), style: hint),
              const SizedBox(height: VroqSpacing.sm),
              ConstrainedBox(
                constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * 0.4),
                child: ReorderableListView(
                  shrinkWrap: true,
                  buildDefaultDragHandles: true,
                  onReorder: (from, to) => setState(() {
                    if (to > from) to--;
                    _order.insert(to, _order.removeAt(from));
                  }),
                  children: [
                    for (var i = 0; i < _order.length; i++)
                      ListTile(
                        key: ValueKey('${_order[i].uri}#$i'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Text('${i + 1}', style: label),
                        title: Text(_order[i].name,
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: _order[i].sizeBytes == null
                            ? null
                            : Text(formatBytes(_order[i].sizeBytes!),
                                style: hint),
                      ),
                  ],
                ),
              ),
            ]);
          case MediaTool.audio || MediaTool.info:
            break;
        }
      }
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: children,
      );
    }

    final canRun = !_loading &&
        _error == null &&
        (tool == MediaTool.merge ||
            tool == MediaTool.compress ||
            _durationUs > 0);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(VroqSpacing.lg, 0, VroqSpacing.lg,
            VroqSpacing.lg + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(MediaToolsScreen.iconFor(tool), color: VroqColors.red),
                const SizedBox(width: VroqSpacing.sm),
                Text(s.t('tools.${tool.name}'),
                    style: Theme.of(context).textTheme.titleLarge),
              ]),
              const SizedBox(height: VroqSpacing.md),
              body,
              const SizedBox(height: VroqSpacing.lg),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: canRun ? _submit : null,
                  child: Text(s.t('tools.run')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- progress

class _ProgressDialog extends StatefulWidget {
  const _ProgressDialog({required this.bridge, required this.request});

  final ToolsBridge bridge;
  final ToolRequest request;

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
      outcome = await widget.bridge.run(widget.request, onProgress: (p) {
        if (mounted) setState(() => _progress = p);
      });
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
        title: Text(s.t('tools.${widget.request.tool.name}')),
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
                    widget.bridge.cancel();
                  },
            child: Text(s.t('common.cancel')),
          ),
        ],
      ),
    );
  }
}

class _DoneSheet extends StatelessWidget {
  const _DoneSheet({required this.bridge, required this.file});

  final ToolsBridge bridge;
  final ExportedFile file;

  String get _name => file.path.split('/').last;

  Future<void> _save(BuildContext context) async {
    final s = S.of(context);
    try {
      final ok = await bridge.saveAs(file.path, _name);
      if (ok && context.mounted) showMessage(context, s.t('export.saved'));
    } catch (e) {
      if (context.mounted) showMessage(context, toolErrorText(s, e));
    }
  }

  Future<void> _share(BuildContext context) async {
    try {
      await bridge.share(file.path);
    } catch (e) {
      if (context.mounted) showMessage(context, toolErrorText(S.of(context), e));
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
            Row(children: [
              const Icon(Icons.check_circle, color: VroqColors.success),
              const SizedBox(width: VroqSpacing.sm),
              Text(s.t('tools.done'),
                  style: Theme.of(context).textTheme.titleLarge),
            ]),
            const SizedBox(height: VroqSpacing.sm),
            Text(_name, style: const TextStyle(color: VroqColors.textPrimary)),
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
            Row(children: [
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
            ]),
          ],
        ),
      ),
    );
  }
}
