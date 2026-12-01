import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';

import '../../l10n/strings.dart';
import '../common/phase_placeholder.dart';
import '../history/export_history_screen.dart';
import '../settings/settings_screen.dart';

class MoreScreen extends StatelessWidget {
  const MoreScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);

    void push(Widget page) => Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => page));

    Widget item(IconData icon, String title, String? badge, Widget page) =>
        Padding(
          padding: const EdgeInsets.only(bottom: VroqSpacing.sm),
          child: VroqPanel(
            onTap: () => push(page),
            child: Row(
              children: [
                Icon(icon, color: VroqColors.red),
                const SizedBox(width: VroqSpacing.lg),
                Expanded(
                  child: Text(title,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w600)),
                ),
                if (badge != null)
                  Text(badge,
                      style: const TextStyle(
                          color: VroqColors.grey, fontSize: 12)),
                const Icon(Icons.chevron_right, color: VroqColors.grey),
              ],
            ),
          ),
        );

    return Scaffold(
      appBar: AppBar(title: Text(s.t('more.title'))),
      body: ListView(
        padding: const EdgeInsets.all(VroqSpacing.lg),
        children: [
          item(
            Icons.auto_awesome_outlined,
            s.t('more.ai'),
            'Phase 4',
            PhasePlaceholder(
              title: s.t('more.ai'),
              icon: Icons.auto_awesome_outlined,
              phase: 4,
              features: const [
                'Speech-to-text provider (subtitles)',
                'ElevenLabs text-to-speech',
                'Translation provider',
                'Own API keys in Android Keystore',
              ],
            ),
          ),
          item(
            Icons.send_outlined,
            s.t('more.publisher'),
            'Phase 5',
            PhasePlaceholder(
              title: s.t('more.publisher'),
              icon: Icons.send_outlined,
              phase: 5,
              features: const [
                'YouTube Data API (OAuth + resumable upload)',
                'TikTok Content Posting API',
                'Instagram Graph API (Reels)',
                'Per-platform status, retry, history',
              ],
            ),
          ),
          item(Icons.history, s.t('more.history'), null,
              const ExportHistoryScreen()),
          item(Icons.settings_outlined, s.t('more.settings'), null,
              const SettingsScreen()),
        ],
      ),
    );
  }
}
