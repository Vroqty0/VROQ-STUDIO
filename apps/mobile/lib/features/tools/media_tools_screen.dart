import 'package:flutter/material.dart';

import '../../l10n/strings.dart';
import '../common/phase_placeholder.dart';

class MediaToolsScreen extends StatelessWidget {
  const MediaToolsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return PhasePlaceholder(
      title: s.t('tools.title'),
      icon: Icons.build_outlined,
      phase: 2,
      features: const [
        'MP4 / MOV / MKV / WEBM',
        'MP3 / WAV / AAC / FLAC',
        'Compress · Trim · Merge',
        'GIF · Thumbnail · Metadata',
      ],
    );
  }
}
