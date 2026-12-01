import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';

import '../../l10n/strings.dart';

/// Shown for modules that are planned but not implemented. It has no buttons
/// that pretend to work (spec §23: no fake functionality).
class PhasePlaceholder extends StatelessWidget {
  const PhasePlaceholder({
    super.key,
    required this.title,
    required this.icon,
    required this.phase,
    required this.features,
  });

  final String title;
  final IconData icon;
  final int phase;
  final List<String> features;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        padding: const EdgeInsets.all(VroqSpacing.lg),
        children: [
          VroqEmptyState(
            icon: icon,
            title: s.t('phase.title'),
            message: s.t('phase.msg', {'n': '$phase'}),
          ),
          VroqPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final f in features)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        const Icon(Icons.schedule,
                            size: 16, color: VroqColors.grey),
                        const SizedBox(width: VroqSpacing.sm),
                        Expanded(
                          child: Text(f,
                              style: const TextStyle(
                                  color: VroqColors.textSecondary)),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
