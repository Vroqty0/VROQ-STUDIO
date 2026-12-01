import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:project_format/project_format.dart';

import '../../app/services.dart';
import '../../app/shell.dart';
import '../../l10n/strings.dart';
import '../common/project_actions.dart';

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

  bool get _dirty =>
      _draft.timeline != _saved.timeline ||
      !_sameTracks(_draft.tracks, _saved.tracks);

  static bool _sameTracks(List<Track> a, List<Track> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].locked != b[i].locked ||
          a[i].hidden != b[i].hidden ||
          a[i].muted != b[i].muted) {
        return false;
      }
    }
    return true;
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
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshHash());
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
          // Preview frame (correct aspect ratio). Playback arrives in Phase 2.
          AspectRatio(
            aspectRatio: 1,
            child: Container(
              color: VroqColors.charcoal,
              alignment: Alignment.center,
              padding: const EdgeInsets.all(VroqSpacing.lg),
              child: AspectRatio(
                aspectRatio: t.width / t.height,
                child: Container(
                  decoration: BoxDecoration(
                    color: VroqColors.black,
                    border: Border.all(color: VroqColors.outline),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    '${t.width}×${t.height}\n$duration',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: VroqColors.grey),
                  ),
                ),
              ),
            ),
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
      ),
    );
  }

  static Track _withFlags(Track t, {bool? locked, bool? hidden, bool? muted}) =>
      Track(
        id: t.id,
        kind: t.kind,
        name: t.name,
        locked: locked ?? t.locked,
        hidden: hidden ?? t.hidden,
        muted: muted ?? t.muted,
        clips: t.clips,
      );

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
    final isAudio = track.kind == TrackKind.audio;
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
            Expanded(child: Text('${track.name} · $label')),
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
