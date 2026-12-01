import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';

import '../../app/services.dart';
import '../../core/format.dart';
import '../../l10n/strings.dart';
import '../../platform/tools_bridge.dart';
import 'media_tools_screen.dart' show toolErrorText;

/// Read-only metadata viewer for one picked file.
class MediaInfoScreen extends StatefulWidget {
  const MediaInfoScreen({super.key, required this.media});

  final PickedMedia media;

  @override
  State<MediaInfoScreen> createState() => _MediaInfoScreenState();
}

class _MediaInfoScreenState extends State<MediaInfoScreen> {
  late final Future<MediaDetails> _details =
      ServicesScope.of(context).tools.info(widget.media.uri);

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s.t('tools.info'))),
      body: FutureBuilder<MediaDetails>(
        future: _details,
        builder: (context, snap) {
          if (snap.hasError) {
            return Padding(
              padding: const EdgeInsets.all(VroqSpacing.lg),
              child: VroqEmptyState(
                icon: Icons.error_outline,
                title: widget.media.name,
                message: toolErrorText(s, snap.error!),
              ),
            );
          }
          final d = snap.data;
          if (d == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return ListView(
            padding: const EdgeInsets.all(VroqSpacing.lg),
            children: [
              _Section(title: s.t('info.file'), rows: [
                (s.t('info.name'), d.name),
                if (d.sizeBytes != null)
                  (s.t('info.size'), '${formatBytes(d.sizeBytes!)} (${d.sizeBytes} B)'),
                if (d.mime != null) (s.t('info.type'), d.mime!),
                if (d.container != null && d.container != d.mime)
                  (s.t('info.container'), d.container!),
                if (d.durationUs != null)
                  (s.t('info.duration'),
                      formatDurationUs(d.durationUs!, tenths: true)),
                if (d.displayWidth != null && d.displayHeight != null)
                  (s.t('info.resolution'),
                      '${d.displayWidth}×${d.displayHeight}'),
                if (d.rotation != 0) (s.t('info.rotation'), '${d.rotation}°'),
                if (d.bitrate != null)
                  (s.t('info.bitrate'), _kbps(d.bitrate!)),
              ]),
              for (final (i, st) in d.streams.indexed)
                _Section(
                  title: '${s.t('info.stream.${_type(st.type)}')} #${i + 1}',
                  rows: [
                    (s.t('info.codec'), st.mime),
                    if (st.width != null && st.height != null)
                      (s.t('info.resolution'), '${st.width}×${st.height}'),
                    if (st.frameRate != null)
                      (s.t('info.fps'), _fps(st.frameRate!)),
                    if (st.sampleRate != null)
                      (s.t('info.sampleRate'), '${st.sampleRate} Hz'),
                    if (st.channels != null)
                      (s.t('info.channels'), '${st.channels}'),
                    if (st.bitrate != null)
                      (s.t('info.bitrate'), _kbps(st.bitrate!)),
                    if (st.durationUs != null)
                      (s.t('info.duration'),
                          formatDurationUs(st.durationUs!, tenths: true)),
                    if (st.language != null) (s.t('info.language'), st.language!),
                  ],
                ),
              if (d.tags.isNotEmpty)
                _Section(title: s.t('info.tags'), rows: [
                  for (final e in d.tags.entries)
                    (_tagLabel(s, e.key), e.value),
                ]),
            ],
          );
        },
      ),
    );
  }

  static String _type(String t) =>
      const {'video', 'audio', 'text'}.contains(t) ? t : 'other';

  static String _kbps(int bps) => '${(bps / 1000).round()} kb/s';

  static String _fps(double f) =>
      f == f.roundToDouble() ? f.toStringAsFixed(0) : f.toStringAsFixed(2);

  static String _tagLabel(S s, String key) {
    final k = 'info.tag.$key';
    final v = s.t(k);
    return v == k ? key : v;
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.rows});

  final String title;
  final List<(String, String)> rows;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: VroqSpacing.md),
      child: VroqPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: const TextStyle(
                    fontWeight: FontWeight.w700, color: VroqColors.red)),
            const SizedBox(height: VroqSpacing.sm),
            for (final (k, v) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 120,
                      child: Text(k,
                          style: const TextStyle(color: VroqColors.grey)),
                    ),
                    Expanded(child: SelectableText(v)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
