import 'dart:io';
import 'dart:typed_data';

import 'package:design_system/design_system.dart';
// Flutter's Clip (clip behaviour) would clash with the timeline Clip.
import 'package:flutter/material.dart' hide Clip;
import 'package:project_format/project_format.dart';

import '../../app/services.dart';
import '../../app/shell.dart';
import '../../core/format.dart';
import '../../domain/edit_history.dart';
import '../../domain/playback_plan.dart';
import '../../domain/timeline_ops.dart';
import '../../l10n/strings.dart';
import '../common/project_actions.dart';
import 'export_sheet.dart';
import 'media_bin.dart';
import 'preview_controller.dart';
import 'preview_view.dart';
import 'timeline_view.dart';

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

  final EditHistory<ProjectManifest> _history = EditHistory();
  final Map<String, File?> _thumbs = {};
  final Map<String, Uint8List?> _waves = {};
  final Set<String> _waveJobs = {};
  String? _selTrackId;
  String? _selClipId;

  // Trim in progress: the draft it started from and what is being trimmed.
  ProjectManifest? _trimBase;
  String? _trimTrackId;
  String? _trimClipId;
  TrimEdge? _trimEdge;

  bool get _dirty =>
      _draft.timeline != _saved.timeline ||
      tracksDiffer(_draft.tracks, _saved.tracks);

  int get _frameUs {
    final t = _draft.timeline;
    return t.fpsNum > 0 ? (1000000 * t.fpsDen / t.fpsNum).round() : 33333;
  }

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
  /// native playlist only when segments actually changed. Skipped while a
  /// trim handle is dragged (the old playlist is used to show frames).
  void _syncPreview() {
    if (!mounted || _trimBase != null) return;
    final plan = _buildPlan();
    final cur = _preview.plan;
    if (!cur.sameSegments(plan) ||
        cur.muted != plan.muted ||
        !cur.sameBeds(plan)) {
      _preview.setPlan(plan);
    }
  }

  PlaybackPlan _buildPlan() {
    final store = ServicesScope.of(context).projects.store;
    return buildPlaybackPlan(_draft, (a) {
      try {
        final f = store.assetFile(_draft.id, a);
        return f.existsSync() ? f.path : null;
      } catch (_) {
        return null;
      }
    });
  }

  Future<void> _export() async {
    await _preview.pause();
    if (!mounted) return;
    await showExportFlow(context, draft: _draft, plan: _buildPlan());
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

  /// Thumbnail per asset, cached so timeline rebuilds do no file checks.
  File? _thumbFor(String assetId) => _thumbs.putIfAbsent(assetId, () {
        try {
          final f = ServicesScope.of(context)
              .projects
              .store
              .thumbnailFile(_draft.id, assetId);
          return f.existsSync() ? f : null;
        } catch (_) {
          return null;
        }
      });

  /// Audio peaks per asset, read once from the project cache. Missing
  /// peaks are built in the background (first time an audio clip shows).
  Uint8List? _peaksFor(String assetId) {
    if (_waves.containsKey(assetId)) return _waves[assetId];
    Uint8List? data;
    File? file;
    try {
      file = ServicesScope.of(context)
          .projects
          .store
          .waveformFile(_draft.id, assetId);
      if (file.existsSync()) data = file.readAsBytesSync();
    } catch (_) {
      data = null;
    }
    _waves[assetId] = data;
    if (data == null && file != null) _buildWaveform(assetId, file);
    return data;
  }

  Future<void> _buildWaveform(String assetId, File dest) async {
    if (!_waveJobs.add(assetId)) return; // once per asset and session
    final bridge = ServicesScope.of(context).media.bridge;
    final a = _asset(assetId);
    final src = _assetFileById(assetId);
    if (!bridge.isSupported || a == null || src == null) return;
    final hasAudio = a.kind == AssetKind.audio ||
        (a.kind == AssetKind.video && a.media?.audioCodec != null);
    if (!hasAudio) return;
    try {
      final n = await bridge.waveform(path: src.path, destPath: dest.path);
      if (n > 0 && mounted) setState(() => _waves.remove(assetId));
    } catch (_) {
      // No waveform is fine: the clip is drawn without one.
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
  /// both also commit pending draft edits. Undo cannot step back over them,
  /// because earlier states may point at files that are gone or not listed.
  void _adoptSaved(ProjectManifest saved) {
    _history.clear();
    _thumbs.clear();
    _waves.clear();
    setState(() {
      _saved = saved;
      _draft = saved;
    });
    _refreshHash();
  }

  /// Every undoable edit goes through here.
  void _apply(ProjectManifest next) {
    if (identical(next, _draft)) return;
    _history.record(_draft);
    setState(() => _draft = next);
  }

  void _undo() {
    final prev = _history.undo(_draft);
    if (prev != null) setState(() => _draft = prev);
  }

  void _redo() {
    final next = _history.redo(_draft);
    if (next != null) setState(() => _draft = next);
  }

  /// Runs a timeline edit and shows why it was refused, if it was.
  void _edit(ProjectManifest Function() op) {
    try {
      _apply(op());
    } on TimelineOpException catch (e) {
      showMessage(context, S.of(context).t('timeline.err.${e.error.name}'));
    }
  }

  void _addToTimeline(AssetRef a) {
    final s = S.of(context);
    try {
      final next = appendClip(_draft, a, clipId: generateId());
      final kind = trackKindFor(a.kind)!;
      _apply(next);
      showMessage(context,
          s.t('media.clipAdded', {'track': s.t('track.${kind.name}')}));
    } on TimelineOpException catch (e) {
      showMessage(context, s.t('timeline.err.${e.error.name}'));
    }
  }

  // ---- selection ----------------------------------------------------------

  (Track, Clip)? get _selection {
    for (final t in _draft.tracks) {
      if (t.id != _selTrackId) continue;
      for (final c in t.clips) {
        if (c.id == _selClipId) return (t, c);
      }
    }
    return null;
  }

  void _select(String? trackId, String? clipId) {
    setState(() {
      _selTrackId = trackId;
      _selClipId = clipId;
    });
  }

  /// Clip the split button cuts: the selected one if the playhead is on it,
  /// otherwise the first clip under the playhead on an unlocked track.
  (Track, Clip)? _splitTarget() {
    final at = _preview.positionUs;
    bool inside(Clip c) =>
        at - c.startUs >= kMinClipDurationUs &&
        c.endUs - at >= kMinClipDurationUs;
    final sel = _selection;
    if (sel != null && inside(sel.$2)) return sel;
    for (final t in _draft.tracks) {
      if (t.locked || t.hidden) continue;
      final c = clipAt(t, at);
      if (c != null && inside(c)) return (t, c);
    }
    return null;
  }

  void _split() {
    final target = _splitTarget();
    if (target == null) {
      showMessage(
          context, S.of(context).t('timeline.err.splitOutside'));
      return;
    }
    final (t, c) = target;
    final tl = _draft.timeline;
    final at = snapToFrame(_preview.positionUs, tl.fpsNum, tl.fpsDen);
    _preview.pause();
    _edit(() => splitClip(_draft, t.id, c.id, at, newClipId: generateId()));
    _select(t.id, c.id);
  }

  void _deleteSelected() {
    final sel = _selection;
    if (sel == null) return;
    final (t, c) = sel;
    if (t.locked) {
      showMessage(context, S.of(context).t('timeline.err.trackLocked'));
      return;
    }
    _apply(removeClip(_draft, t.id, c.id));
    _select(null, null);
  }

  void _moveSelected(int step) {
    final sel = _selection;
    if (sel == null) return;
    _edit(() => moveClip(_draft, sel.$1.id, sel.$2.id, step));
  }

  // ---- trimming -----------------------------------------------------------

  void _trimStart(String trackId, String clipId, TrimEdge edge) {
    _preview.pause();
    _preview.beginScrub();
    _trimBase = _draft;
    _trimTrackId = trackId;
    _trimClipId = clipId;
    _trimEdge = edge;
  }

  Clip? _clipIn(ProjectManifest m, String? trackId, String? clipId) {
    for (final t in m.tracks) {
      if (t.id != trackId) continue;
      for (final c in t.clips) {
        if (c.id == clipId) return c;
      }
    }
    return null;
  }

  void _trimUpdate(int rawDeltaUs) {
    final base = _trimBase;
    final edge = _trimEdge;
    if (base == null || edge == null) return;
    final tl = base.timeline;
    final delta = snapToFrame(rawDeltaUs, tl.fpsNum, tl.fpsDen);
    final ProjectManifest next;
    try {
      next = trimClip(base, _trimTrackId!, _trimClipId!, edge, delta);
    } on TimelineOpException {
      return;
    }
    setState(() => _draft = next);

    // Show the frame at the new edge. The preview still plays the playlist
    // from before the drag, where the original clip covers
    // [start, end); positions outside it cannot be shown until release.
    final before = _clipIn(base, _trimTrackId, _trimClipId);
    final after = _clipIn(next, _trimTrackId, _trimClipId);
    if (before == null || after == null) return;
    if (_asset(before.assetId)?.kind == AssetKind.image) return;
    final sourceUs = edge == TrimEdge.start
        ? after.sourceInUs
        : after.sourceInUs + after.durationUs - _frameUs;
    final target = (before.startUs + sourceUs - before.sourceInUs)
        .clamp(before.startUs, before.endUs - 1);
    _preview.seek(target, fast: true);
  }

  void _trimEnd() {
    final base = _trimBase;
    final edge = _trimEdge;
    _trimBase = null;
    if (base == null) return;
    if (!identical(base, _draft)) _history.record(base);
    final c = _clipIn(_draft, _trimTrackId, _trimClipId);
    var at = _preview.positionUs;
    if (c != null) {
      at = edge == TrimEdge.start
          ? c.startUs
          : (c.endUs - _frameUs).clamp(c.startUs, c.endUs);
    }
    _preview.endScrub(at);
    // Rebuild so the post-frame sync loads the trimmed playlist.
    setState(() {});
  }

  // ---- settings -----------------------------------------------------------

  void _setAspect(AspectPreset p) {
    final t = _draft.timeline;
    _apply(_draft.copyWith(
      timeline: TimelineSettings(
        width: p.defaultWidth,
        height: p.defaultHeight,
        fpsNum: t.fpsNum,
        fpsDen: t.fpsDen,
        aspect: p,
      ),
    ));
  }

  void _setFps(int fps) {
    final t = _draft.timeline;
    _apply(_draft.copyWith(
      timeline: TimelineSettings(
        width: t.width,
        height: t.height,
        fpsNum: fps,
        fpsDen: 1,
        aspect: t.aspect,
      ),
    ));
  }

  AssetRef? _asset(String id) {
    for (final a in _draft.assets) {
      if (a.id == id) return a;
    }
    return null;
  }

  /// Thumbnail of the first visual clip, shown in the preview frame.
  File? _posterFile() {
    for (final t in _draft.tracks) {
      if (t.kind != TrackKind.video || t.hidden || t.clips.isEmpty) continue;
      final first = t.clips.reduce((a, b) => a.startUs <= b.startUs ? a : b);
      final f = _thumbFor(first.assetId);
      if (f != null) return f;
    }
    return null;
  }

  void _updateTrack(int i, Track Function(Track) f) {
    final tracks = [..._draft.tracks];
    tracks[i] = f(tracks[i]);
    _apply(_draft.copyWith(tracks: tracks));
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final services = ServicesScope.of(context);
    final core = services.core;
    final t = _draft.timeline;
    String fmt(int us) => core.isAvailable
        ? core.formatTimecode(us, t.fpsNum, t.fpsDen)
        : formatDurationUs(us);
    final duration = core.isAvailable
        ? core.formatTimecode(_draft.durationUs, t.fpsNum, t.fpsDen)
        : '--:--:--:--';
    final poster = _posterFile();
    final sel = _selection;
    final selEditable = sel != null && !sel.$1.locked;
    // Every draft change rebuilds this widget; keep the preview in step.
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncPreview());

    return Scaffold(
      appBar: AppBar(
        title: Text(_draft.name, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: s.t('export.title'),
            icon: const Icon(Icons.ios_share),
            onPressed:
                _draft.durationUs > 0 && _trimBase == null ? _export : null,
          ),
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
      body: LayoutBuilder(
        builder: (context, box) {
          final previewH = (box.maxHeight * 0.34).clamp(150.0, 420.0);
          return Column(
            children: [
              SizedBox(
                height: previewH,
                child: PreviewFrame(
                  controller: _preview,
                  aspect: t.width / t.height,
                  label: '${t.width}×${t.height}\n$duration',
                  poster: poster,
                  fileFor: _assetFileById,
                ),
              ),
              TransportBar(
                controller: _preview,
                formatUs: fmt,
                trailing: [
                  IconButton(
                    tooltip: s.t('editor.undo'),
                    onPressed: _history.canUndo ? _undo : null,
                    icon: const Icon(Icons.undo),
                  ),
                  IconButton(
                    tooltip: s.t('editor.redo'),
                    onPressed: _history.canRedo ? _redo : null,
                    icon: const Icon(Icons.redo),
                  ),
                ],
              ),
              TimelineView(
                draft: _draft,
                controller: _preview,
                selectedClipId: _selClipId,
                onSelect: _select,
                onTrimStart: _trimStart,
                onTrimUpdate: _trimUpdate,
                onTrimEnd: _trimEnd,
                thumbFor: _thumbFor,
                peaksFor: _peaksFor,
                assetName: (id) => _asset(id)?.displayName ?? '?',
              ),
              _ClipToolbar(
                onSplit: _draft.durationUs > 0 ? _split : null,
                onDelete: selEditable ? _deleteSelected : null,
                onMoveLeft: selEditable ? () => _moveSelected(-1) : null,
                onMoveRight: selEditable ? () => _moveSelected(1) : null,
              ),
              const Divider(height: 1),
              Expanded(child: _panels(context, duration)),
            ],
          );
        },
      ),
    );
  }

  Widget _panels(BuildContext context, String duration) {
    final s = S.of(context);
    final t = _draft.timeline;
    return ListView(
      padding: const EdgeInsets.fromLTRB(
          VroqSpacing.lg, VroqSpacing.md, VroqSpacing.lg, VroqSpacing.xl),
      children: [
        VroqPanel(
          child: Row(
            children: [
              const Icon(Icons.info_outline, size: 18, color: VroqColors.grey),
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

/// Actions on the selected clip (split also works without a selection).
class _ClipToolbar extends StatelessWidget {
  const _ClipToolbar({
    required this.onSplit,
    required this.onDelete,
    required this.onMoveLeft,
    required this.onMoveRight,
  });

  final VoidCallback? onSplit;
  final VoidCallback? onDelete;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    Widget item(IconData icon, String key, VoidCallback? onTap) => Expanded(
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: VroqSpacing.xs),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon,
                      size: 20,
                      color: onTap == null
                          ? VroqColors.outline
                          : VroqColors.textPrimary),
                  const SizedBox(height: 2),
                  Text(
                    s.t(key),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: onTap == null
                          ? VroqColors.outline
                          : VroqColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
    return Row(
      children: [
        item(Icons.content_cut, 'clip.split', onSplit),
        item(Icons.chevron_left, 'clip.moveLeft', onMoveLeft),
        item(Icons.chevron_right, 'clip.moveRight', onMoveRight),
        item(Icons.delete_outline, 'clip.delete', onDelete),
      ],
    );
  }
}

class _TrackRow extends StatelessWidget {
  const _TrackRow({
    required this.track,
    required this.label,
    required this.onLock,
    required this.onHide,
    required this.onMute,
  });

  final Track track;
  final String label;
  final VoidCallback onLock;
  final VoidCallback onHide;
  final VoidCallback onMute;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final isAudio = track.kind == TrackKind.audio;
    final n = track.clips.length;
    return Padding(
      padding: const EdgeInsets.only(bottom: VroqSpacing.sm),
      child: VroqPanel(
        padding: const EdgeInsets.symmetric(
            horizontal: VroqSpacing.md, vertical: VroqSpacing.xs),
        child: Row(
          children: [
            Icon(isAudio ? Icons.graphic_eq : Icons.videocam_outlined,
                color: VroqColors.grey, size: 20),
            const SizedBox(width: VroqSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${track.name} · $label'),
                  if (n > 0)
                    Text(
                      '${s.t('media.clipCount', {'n': '$n'})} · ${formatDurationUs(track.endUs)}',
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
                    color: track.hidden ? VroqColors.red : VroqColors.grey),
              ),
            IconButton(
              onPressed: onMute,
              icon: Icon(track.muted ? Icons.volume_off : Icons.volume_up,
                  color: track.muted ? VroqColors.red : VroqColors.grey),
            ),
          ],
        ),
      ),
    );
  }
}
