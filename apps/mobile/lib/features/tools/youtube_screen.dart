import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/services.dart';
import '../../core/format.dart';
import '../../data/export_history_repository.dart';
import '../../domain/instagram_download.dart';
import '../../domain/youtube_download.dart';
import '../../l10n/strings.dart';
import '../../platform/export_bridge.dart';
import '../../platform/youtube_bridge.dart';
import '../common/project_actions.dart';
import 'media_tools_screen.dart' show toolErrorText;

/// User-facing text for a download failure.
String youtubeErrorText(S s, Object error, {bool instagram = false}) {
  if (error is InstagramException) return s.t('ig.err.${error.code}');
  if (error is PlatformException) {
    const known = {
      'live', 'no_stream', 'age', 'private', 'region', 'paid', 'unavailable',
      'blocked', 'extract', 'network', 'expired', 'gallery', 'permission',
      'no_app',
    };
    const instagramOwn = {'blocked', 'extract', 'network', 'unsupported'};
    if (instagram && instagramOwn.contains(error.code)) {
      return s.t('ig.err.${error.code}', {'e': error.message ?? ''});
    }
    if (known.contains(error.code)) {
      return s.t('yt.err.${error.code}', {'e': error.message ?? ''});
    }
  }
  return toolErrorText(s, error);
}

/// Paste a YouTube or Instagram link, pick MP4 (quality) or M4A, download,
/// and the file goes straight to the gallery (Movies/VROQ) or music (Music/VROQ).
class YoutubeScreen extends StatefulWidget {
  const YoutubeScreen({super.key, this.initialText});

  final String? initialText;

  @override
  State<YoutubeScreen> createState() => _YoutubeScreenState();
}

class _YoutubeScreenState extends State<YoutubeScreen> {
  late final TextEditingController _link =
      TextEditingController(text: widget.initialText ?? '');
  bool _loading = false;
  String? _error;

  /// What the link holds: one video, or several for an Instagram carousel.
  List<YoutubeVideo> _videos = const [];
  YoutubeVideo? _video;
  bool _instagram = false;
  YoutubeKind _kind = YoutubeKind.video;
  YoutubeFormat? _videoFormat;

  @override
  void initState() {
    super.initState();
    if ((widget.initialText ?? '').isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _resolve());
    }
  }

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty || !mounted) return;
    _link.text = text;
    await _resolve();
  }

  Future<void> _resolve() async {
    final s = S.of(context);
    FocusScope.of(context).unfocus();
    final bridge = ServicesScope.of(context).youtube;
    final youtube = normalizeYoutubeUrl(_link.text);
    final instagram =
        youtube == null ? normalizeInstagramUrl(_link.text) : null;
    if (youtube == null && instagram == null) {
      setState(() {
        _error = s.t('yt.err.invalid_url');
        _video = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _video = null;
      _instagram = instagram != null;
    });
    try {
      final videos = instagram != null
          ? await resolveInstagram(instagram, bridge.readInstagramPage)
          : [await bridge.resolve(youtube!)];
      if (!mounted) return;
      setState(() {
        _videos = videos;
        _select(videos.first);
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error =
            youtubeErrorText(s, e, instagram: instagram != null));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _select(YoutubeVideo v) {
    _video = v;
    _videoFormat = v.defaultVideo();
    _kind = _videoFormat != null ? YoutubeKind.video : YoutubeKind.audio;
  }

  YoutubeFormat? get _chosen => _kind == YoutubeKind.audio
      ? _video?.audioFormat
      : _videoFormat;

  Future<void> _download() async {
    final video = _video;
    final format = _chosen;
    if (video == null || format == null) return;
    final s = S.of(context);
    final services = ServicesScope.of(context);
    final bridge = services.youtube;
    final instagram = _instagram;
    final baseName = youtubeBaseName(video.title,
        fallback: instagram ? 'Instagram' : 'YouTube');

    final outcome = await showDialog<Object>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ProgressDialog(
          bridge: bridge, format: format, baseName: baseName),
    );
    try {
      await services.exportHistory.record(
        fileName: outcome is ExportedFile
            ? outcome.path.split('/').last
            : '$baseName.${format.extension}',
        preset: instagram ? 'tool:instagram' : 'tool:youtube',
        status: switch (outcome) {
          ExportedFile _ => ExportStatus.done,
          PlatformException(code: 'cancelled') => ExportStatus.cancelled,
          _ => ExportStatus.failed,
        },
      );
    } catch (_) {}
    if (!mounted) return;

    switch (outcome) {
      case ExportedFile file:
        GallerySave? saved;
        Object? saveError;
        try {
          saved = await bridge.saveToGallery(file.path);
        } catch (e) {
          saveError = e;
        }
        if (!mounted) return;
        await showModalBottomSheet<void>(
          context: context,
          showDragHandle: true,
          builder: (_) => _DoneSheet(
            bridge: bridge,
            file: file,
            saved: saved,
            saveError: saveError,
          ),
        );
      case PlatformException(code: 'cancelled'):
        showMessage(context, s.t('tools.cancelled'));
      case final Object error:
        showMessage(
            context, youtubeErrorText(s, error, instagram: instagram));
      case null:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final supported = ServicesScope.of(context).youtube.isSupported;
    final video = _video;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('tools.download'))),
      body: !supported
          ? VroqEmptyState(
              icon: Icons.smart_display_outlined,
              title: s.t('tools.download'),
              message: s.t('tools.unsupported'),
            )
          : ListView(
              padding: const EdgeInsets.all(VroqSpacing.lg),
              children: [
                TextField(
                  controller: _link,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _resolve(),
                  decoration: InputDecoration(
                    labelText: s.t('yt.link'),
                    hintText: 'youtu.be/… , instagram.com/reel/…',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: s.t('yt.paste'),
                      icon: const Icon(Icons.content_paste),
                      onPressed: _loading ? null : _paste,
                    ),
                  ),
                ),
                const SizedBox(height: VroqSpacing.sm),
                FilledButton.icon(
                  onPressed: _loading ? null : _resolve,
                  icon: const Icon(Icons.search),
                  label: Text(s.t('yt.find')),
                ),
                const SizedBox(height: VroqSpacing.lg),
                if (_loading)
                  const Center(child: CircularProgressIndicator())
                else if (_error != null)
                  Text(_error!, style: const TextStyle(color: VroqColors.red))
                else if (video != null)
                  ..._videoSection(s, video),
                const SizedBox(height: VroqSpacing.xl),
                Text(s.t('yt.note'),
                    style:
                        const TextStyle(color: VroqColors.grey, fontSize: 12)),
              ],
            ),
    );
  }

  List<Widget> _videoSection(S s, YoutubeVideo video) {
    final videos = video.videoFormats;
    final audio = video.audioFormat;
    final chosen = _chosen;
    return [
      if (_videos.length > 1) ...[
        Text(s.t('ig.several', {'n': '${_videos.length}'}),
            style: const TextStyle(color: VroqColors.textSecondary)),
        const SizedBox(height: VroqSpacing.xs),
        Wrap(
          spacing: VroqSpacing.sm,
          runSpacing: VroqSpacing.xs,
          children: [
            for (final (i, v) in _videos.indexed)
              ChoiceChip(
                label: Text('${i + 1}'),
                selected: identical(v, video),
                onSelected: (_) => setState(() => _select(v)),
              ),
          ],
        ),
        const SizedBox(height: VroqSpacing.md),
      ],
      VroqPanel(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (video.thumbnail != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.network(
                  video.thumbnail!,
                  width: 120,
                  height: 68,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const SizedBox(
                      width: 120,
                      height: 68,
                      child: Icon(Icons.smart_display_outlined,
                          color: VroqColors.grey)),
                ),
              ),
            const SizedBox(width: VroqSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(video.title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (video.uploader != null) video.uploader!,
                      if (video.durationS > 0)
                        formatDurationUs(video.durationS * 1000000),
                    ].join(' · '),
                    style: const TextStyle(
                        color: VroqColors.textSecondary, fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: VroqSpacing.lg),
      SegmentedButton<YoutubeKind>(
        segments: [
          ButtonSegment(
            value: YoutubeKind.video,
            icon: const Icon(Icons.movie_outlined),
            label: Text(s.t('yt.video')),
            enabled: videos.isNotEmpty,
          ),
          ButtonSegment(
            value: YoutubeKind.audio,
            icon: const Icon(Icons.music_note_outlined),
            label: Text(s.t('yt.audio')),
            enabled: audio != null,
          ),
        ],
        selected: {_kind},
        onSelectionChanged: (v) => setState(() => _kind = v.first),
      ),
      const SizedBox(height: VroqSpacing.md),
      if (_kind == YoutubeKind.video) ...[
        Text(s.t('tools.quality'),
            style: const TextStyle(color: VroqColors.textSecondary)),
        const SizedBox(height: VroqSpacing.xs),
        Wrap(
          spacing: VroqSpacing.sm,
          runSpacing: VroqSpacing.xs,
          children: [
            for (final f in videos)
              ChoiceChip(
                label: Text(f.label),
                selected: _videoFormat?.id == f.id,
                onSelected: (_) => setState(() => _videoFormat = f),
              ),
          ],
        ),
      ] else if (audio != null)
        Text(s.t('yt.audioInfo', {'q': audio.label}),
            style: const TextStyle(color: VroqColors.textSecondary)),
      const SizedBox(height: VroqSpacing.sm),
      if (chosen?.sizeBytes != null)
        Text(s.t('tools.estimate', {'size': formatBytes(chosen!.sizeBytes!)}),
            style: const TextStyle(color: VroqColors.grey, fontSize: 12)),
      const SizedBox(height: VroqSpacing.lg),
      FilledButton.icon(
        onPressed: chosen == null ? null : _download,
        icon: const Icon(Icons.download),
        label: Text(s.t(_kind == YoutubeKind.audio ? 'yt.getAudio' : 'yt.getVideo')),
      ),
      const SizedBox(height: VroqSpacing.xs),
      Text(
        s.t(_kind == YoutubeKind.audio ? 'yt.whereAudio' : 'yt.whereVideo'),
        style: const TextStyle(color: VroqColors.grey, fontSize: 12),
      ),
    ];
  }
}

// ---------------------------------------------------------------- progress

class _ProgressDialog extends StatefulWidget {
  const _ProgressDialog(
      {required this.bridge, required this.format, required this.baseName});

  final YoutubeBridge bridge;
  final YoutubeFormat format;
  final String baseName;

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
      outcome = await widget.bridge.download(widget.format,
          baseName: widget.baseName, onProgress: (p) {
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
        title: Text(s.t('yt.downloading')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.baseName,
                maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: VroqSpacing.md),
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

// ---------------------------------------------------------------- done

class _DoneSheet extends StatelessWidget {
  const _DoneSheet({
    required this.bridge,
    required this.file,
    required this.saved,
    required this.saveError,
  });

  final YoutubeBridge bridge;
  final ExportedFile file;
  final GallerySave? saved;
  final Object? saveError;

  String get _name => file.path.split('/').last;

  Future<void> _guard(BuildContext context, Future<void> Function() body) async {
    try {
      await body();
    } catch (e) {
      if (context.mounted) showMessage(context, youtubeErrorText(S.of(context), e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final g = saved;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            VroqSpacing.lg, 0, VroqSpacing.lg, VroqSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(g != null ? Icons.check_circle : Icons.warning_amber,
                  color: g != null ? VroqColors.success : VroqColors.warning),
              const SizedBox(width: VroqSpacing.sm),
              Expanded(
                child: Text(
                    g != null ? s.t('yt.saved') : s.t('tools.done'),
                    style: Theme.of(context).textTheme.titleLarge),
              ),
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
            if (g != null)
              Text(s.t('yt.savedIn', {'folder': g.folder}),
                  style: const TextStyle(color: VroqColors.grey, fontSize: 12))
            else if (saveError != null)
              Text(youtubeErrorText(s, saveError!),
                  style: const TextStyle(color: VroqColors.red, fontSize: 12)),
            const SizedBox(height: VroqSpacing.lg),
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _guard(context, () => bridge.share(file.path)),
                  icon: const Icon(Icons.share),
                  label: Text(s.t('export.share')),
                ),
              ),
              const SizedBox(width: VroqSpacing.sm),
              Expanded(
                child: g != null
                    ? FilledButton.icon(
                        onPressed: () =>
                            _guard(context, () => bridge.open(g.uri, g.mime)),
                        icon: const Icon(Icons.play_arrow),
                        label: Text(s.t('yt.open')),
                      )
                    : FilledButton.icon(
                        onPressed: () => _guard(context, () async {
                          final r = await bridge.saveToGallery(file.path);
                          if (context.mounted) {
                            showMessage(context,
                                s.t('yt.savedIn', {'folder': r.folder}));
                          }
                        }),
                        icon: const Icon(Icons.save_alt),
                        label: Text(s.t('yt.saveAgain')),
                      ),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}
