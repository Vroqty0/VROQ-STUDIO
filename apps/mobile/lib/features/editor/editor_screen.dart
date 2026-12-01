import 'dart:io';

import 'package:design_system/design_system.dart';
// Flutter's Clip (clip behaviour) would clash with the timeline Clip.
import 'package:flutter/material.dart' hide Clip;
import 'package:project_format/project_format.dart';

import '../../app/services.dart';
import '../../app/shell.dart';
import '../../core/format.dart';
import '../../domain/playback_plan.dart';
import '../../domain/timeline_ops.dart';
import '../../l10n/strings.dart';
import '../common/project_actions.dart';
import 'media_bin.dart';
import 'preview_controller.dart';
import 'preview_view.dart';

class EditorScreen extends StatelessWidget {
  const EditorScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final service = ServicesScope.of(context).projects;
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final current = service.current;
        if (current == null) {
          return Scaffold(
            appBar: AppBar(title: Text(s.t('nav.editor'))),
            body: VroqEmptyState(
              icon: Icons.movie_creation_outlined,
              title: s.t('editor.none.title'),
              message: s.t('editor.none.msg'),
              action: Wrap(
                spacing: VroqSpacing.sm,
                children: [
                  OutlinedButton(
                    onPressed: () => AppShell.goTo(context, AppTab.projects),
                    child: Text(s.t('nav.projects')),
                  ),
                  FilledButton(
                    onPressed: () => createProjectFlow(context),
                    child: Text(s.t('home.newProject')),
                  ),
                ],
              ),
            ),
          );
        }
        return _EditorBody(key: ValueKey(current.id), initial: current);
      },
    );
  }
}

class _EditorBody extends StatefulWidget {
  const _EditorBody({super.key, required this.initial});

  final ProjectManifest initial;

  @override
  State<_EditorBody> createState() => _EditorBodyState();
}

class _EditorBodyState extends State<_EditorBody> {
  late ProjectManifest _draft = widget.initial;
  late ProjectManifest _saved = widget.initial;
  bool _saving = false;
  String? _hash;
  late final PreviewController _preview;
  late final AppLifecycleListener _lifecycle;
  bool _tabVisible = true;

  bool get _dirty =>
      _draft.timeline != _saved.timeline ||
      tracksDiffer(_draft.tracks, _saved.tracks);

  @override
  void didUpdateWidget(covariant _EditorBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Name can change from the Projects tab while the editor is open.
    final name = widget.initial.name;
    if (name != _saved.name) {
      _saved = _saved.copyWith(name: name);
      _draft = _draft.copyWith(name: name);
    }
  }

  @override
  void initState() {
    super.initState();
    _preview = PreviewController(ServicesScope.of(context).player);
    // Stop sound when the app goes to the background.
    _lifecycle = AppLifecycleListener(onHide: _preview.pause);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshHash();
      _syncPreview();
      _preview.ensureStarted();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The shell keeps tabs alive in an IndexedStack and turns tickers off
    // for hidden ones; pause when the user leaves the editor tab.
    final visible = TickerMode.valuesOf(context).enabled;
    if (_tabVisible && !visible) _preview.pause();
    _tabVisible = visible;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _preview.dispose();
    super.dispose();
  }

  /// Rebuilds the playback plan from the draft; the controller reloads the
  /// native playlist only when segments actually changed.
  void _syncPreview() {
    if (!mounted) return;
    final store = ServicesScope.of(context).projects.store;
    final plan = buildPlaybackPlan(_draft, (a) {
      try {
        final f = store.assetFile(_draft.id, a);
        return f.existsSync() ? f.path : null;
      } catch (_) {
        return null;
      }
    });
    final cur = _preview.plan;
    if (!cur.sameSegments(plan) || cur.muted != plan.muted) {
      _preview.setPlan(plan);
    }
  }

  File? _assetFileById(String id) {
    final a = _asset(id);
    if (a == null) return null;
    try {
      final f = ServicesScope.of(context).projects.store.assetFile(_draft.id, a);
      return f.existsSync() ? f : null;
    } catch (_) {
      return null;
    }
  }

  void _refreshHash() {
    if (!mounted) return;
    final service = ServicesScope.of(context).projects;
    String? h;
    try {
      h = service.manifestHash(_saved.id);
    } catch (_) {
      h = null;
    }
    setState(() => _hash = h);
  }

  Future<void> _save() async {
    final s = S.of(context);
    final service = ServicesScope.of(context).projects;
    setState(() => _saving = true);
    try {
      final saved = await service.saveCurrent(_draft);
      if (!mounted) return;
      setState(() {
        _saved = saved;
        _draft = saved;
      });
      _refreshHash();
      showMessage(context, s.t('editor.saved'));
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Import and removal save immediately (files and manifest must agree);
  /// both also commit pending draft edits.
  void _adoptSaved(ProjectManifest saved) {
    setState(() {
      _saved = saved;
      _draft = saved;
    });
    _refreshHash();
  }

  void _addToTimeline(AssetRef a) {
    final s = S.of(context);
    try {
      final next = appendClip(_draft, a, clipId: generateId());
      final kind = trackKindFor(a.kind)!;
      setState(() => _draft = next);
      showMessage(context,
          s.t('media.clipAdded', {'track': s.t('track.${kind.name}')}));
    } on TimelineOpException catch (e) {
      showMessage(context, s.t('timeline.err.${e.error.name}'));
    }
  }

  void _removeClip(Track t, Clip c) {
    setState(() => _draft = removeClip(_draft, t.id, c.id));
  }

  void _setAspect(AspectPreset p) {
    final t = _draft.timeline;
    setState(() {
      _draft = _draft.copyWith(
        timeline: TimelineSettings(
          width: p.defaultWidth,
          height: p.defaultHeight,
          fpsNum: t.fpsNum,
          fpsDen: t.fpsDen,
          aspect: p,
        ),
      );
    });
  }

  void _setFps(int fps) {
    final t = _draft.timeline;
    setState(() {
      _draft = _draft.copyWith(
        timeline: TimelineSettings(
          width: t.width,
          height: t.height,
          fpsNum: fps,
          fpsDen: 1,
          aspect: t.aspect,
        ),
      );
    });
  }

  AssetRef? _asset(String id) {
    for (final a in _draft.assets) {
      if (a.id == id) return a;
    }
    return null;
  }

  /// Thumbnail of the first visual clip, shown in the preview frame.
  File? _posterFile() {
    final store = ServicesScope.of(context).projects.store;
    for (final t in _draft.tracks) {
      if (t.kind != TrackKind.video || t.hidden || t.clips.isEmpty) continue;
      final first = t.clips.reduce((a, b) => a.startUs <= b.startUs ? a : b);
      final f = store.thumbnailFile(_draft.id, first.assetId);
      if (f.existsSync()) return f;
    }
    return null;
  }

  void _updateTrack(int i, Track Function(Track) f) {
    final tracks = [..._draft.tracks];
    tracks[i] = f(tracks[i]);
    setState(() => _draft = _draft.copyWith(tracks: tracks));
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final services = ServicesScope.of(context);
    final core = services.core;
    final t = _draft.timeline;
    final duration = core.isAvailable
        ? core.formatTimecode(_draft.durationUs, t.fpsNum, t.fpsDen)
        : '--:--:--:--';
    final poster = _posterFile();
    // Every draft change rebuilds this widget; keep the preview in step.
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncPreview());

    return Scaffold(
      appBar: AppBar(
        title: Text(_draft.name, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: s.t('editor.close'),
            icon: const Icon(Icons.close),
            onPressed: services.projects.close,
          ),
          Padding(
            padding: const EdgeInsets.only(right: VroqSpacing.sm),
            child: FilledButton(
              onPressed: _dirty && !_saving ? _save : null,
              child: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(s.t('common.save')),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
            VroqSpacing.lg, 0, VroqSpacing.lg, VroqSpacing.xl),
        children: [
          PreviewFrame(
            controller: _preview,
            aspect: t.width / t.height,
            label: '${t.width}×${t.height}\n$duration',
            poster: poster,
            fileFor: _assetFileById,
          ),
          TransportBar(
            controller: _preview,
            formatUs: (us) => core.isAvailable
                ? core.formatTimecode(us, t.fpsNum, t.fpsDen)
                : formatDurationUs(us),
          ),
          const SizedBox(height: VroqSpacing.md),
          VroqPanel(
            child: Row(
              children: [
                const Icon(Icons.info_outline,
                    size: 18, color: VroqColors.grey),
                const SizedBox(width: VroqSpacing.md),
                Expanded(
                  child: Text(s.t('editor.phase'),
                      style: const TextStyle(
                          color: VroqColors.textSecondary, fontSize: 13)),
                ),
              ],
            ),
          ),
          VroqSectionHeader(s.t('editor.media')),
          MediaBin(
            draft: _draft,
            onSaved: _adoptSaved,
            onAddToTimeline: _addToTimeline,
          ),
          VroqSectionHeader(s.t('editor.tracks')),
          for (var i = 0; i < _draft.tracks.length; i++)
            _TrackRow(
              track: _draft.tracks[i],
              label: s.t('track.${_draft.tracks[i].kind.name}'),
              assetName: (id) => _asset(id)?.displayName ?? '?',
              formatUs: (us) => core.isAvailable
                  ? core.formatTimecode(us, t.fpsNum, t.fpsDen)
                  : formatDurationUs(us),
              onRemoveClip: (c) => _removeClip(_draft.tracks[i], c),
              onLock: () =>
                  _updateTrack(i, (tr) => _withFlags(tr, locked: !tr.locked)),
              onHide: () =>
                  _updateTrack(i, (tr) => _withFlags(tr, hidden: !tr.hidden)),
              onMute: () =>
                  _updateTrack(i, (tr) => _withFlags(tr, muted: !tr.muted)),
            ),
          VroqSectionHeader(s.t('editor.timeline')),
          Text(s.t('create.aspect'),
              style: const TextStyle(color: VroqColors.textSecondary)),
          const SizedBox(height: VroqSpacing.sm),
          Wrap(
            spacing: VroqSpacing.sm,
            runSpacing: VroqSpacing.sm,
            children: [
              for (final p in const [
                AspectPreset.portrait9x16,
                AspectPreset.landscape16x9,
                AspectPreset.square1x1,
                AspectPreset.portrait4x5,
              ])
                ChoiceChip(
                  label: Text(p.id),
                  selected: t.aspect == p,
                  onSelected: (_) => _setAspect(p),
                ),
            ],
          ),
          const SizedBox(height: VroqSpacing.lg),
          Text(s.t('editor.fps'),
              style: const TextStyle(color: VroqColors.textSecondary)),
          const SizedBox(height: VroqSpacing.sm),
          Wrap(
            spacing: VroqSpacing.sm,
            children: [
              for (final f in const [24, 25, 30, 60])
                ChoiceChip(
                  label: Text('$f'),
                  selected: t.fpsDen == 1 && t.fpsNum == f,
                  onSelected: (_) => _setFps(f),
                ),
            ],
          ),
          const SizedBox(height: VroqSpacing.lg),
          VroqPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _kv(s.t('editor.resolution'), '${t.width}×${t.height}'),
                _kv(s.t('editor.duration'), duration),
                const SizedBox(height: VroqSpacing.sm),
                Text(s.t('editor.integrity'),
                    style: const TextStyle(color: VroqColors.grey)),
                const SizedBox(height: 2),
                SelectableText(
                  _hash ?? s.t('editor.integrityUnavailable'),
                  style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      color: VroqColors.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static Track _withFlags(Track t, {bool? locked, bool? hidden, bool? muted}) =>
      t.copyWith(locked: locked, hidden: hidden, muted: muted);

  static Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Expanded(
                child: Text(k,
                    style: const TextStyle(color: VroqColors.grey))),
            Text(v),
          ],
        ),
      );
}

class _TrackRow extends StatelessWidget {
  const _TrackRow({
    required this.track,
    required this.label,
    required this.assetName,
    required this.formatUs,
    required this.onRemoveClip,
    required this.onLock,
    required this.onHide,
    required this.onMute,
  });

  final Track track;
  final String label;
  final String Function(String assetId) assetName;
  final String Function(int us) formatUs;
  final void Function(Clip) onRemoveClip;
  final VoidCallback onLock;
  final VoidCallback onHide;
  final VoidCallback onMute;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final isAudio = track.kind == TrackKind.audio;
    final clips = [...track.clips]
      ..sort((a, b) => a.startUs.compareTo(b.startUs));
    return Padding(
      padding: const EdgeInsets.only(bottom: VroqSpacing.sm),
      child: VroqPanel(
        padding: const EdgeInsets.symmetric(
            horizontal: VroqSpacing.md, vertical: VroqSpacing.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(isAudio ? Icons.graphic_eq : Icons.videocam_outlined,
                    color: VroqColors.grey, size: 20),
                const SizedBox(width: VroqSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${track.name} · $label'),
                      if (clips.isNotEmpty)
                        Text(
                          '${s.t('media.clipCount', {'n': '${clips.length}'})} · ${formatUs(track.endUs)}',
                          style: const TextStyle(
                              color: VroqColors.grey, fontSize: 12),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: onLock,
                  icon: Icon(track.locked ? Icons.lock : Icons.lock_open,
                      color: track.locked ? VroqColors.red : VroqColors.grey),
                ),
                if (!isAudio)
                  IconButton(
                    onPressed: onHide,
                    icon: Icon(
                        track.hidden ? Icons.visibility_off : Icons.visibility,
                        color:
                            track.hidden ? VroqColors.red : VroqColors.grey),
                  ),
                IconButton(
                  onPressed: onMute,
                  icon: Icon(track.muted ? Icons.volume_off : Icons.volume_up,
                      color: track.muted ? VroqColors.red : VroqColors.grey),
                ),
              ],
            ),
            if (clips.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: VroqSpacing.sm),
                child: Wrap(
                  spacing: VroqSpacing.xs,
                  runSpacing: VroqSpacing.xs,
                  children: [
                    for (final c in clips)
                      InputChip(
                        label: Text(
                          '${assetName(c.assetId)} · ${formatUs(c.durationUs)}',
                          overflow: TextOverflow.ellipsis,
                        ),
                        visualDensity: VisualDensity.compact,
                        deleteButtonTooltipMessage: s.t('track.removeClip'),
                        onDeleted:
                            track.locked ? null : () => onRemoveClip(c),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
