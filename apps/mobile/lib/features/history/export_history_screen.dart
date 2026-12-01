import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';

import '../../app/services.dart';
import '../../core/format.dart';
import '../../data/export_history_repository.dart';
import '../../l10n/strings.dart';

/// Log of recent exports and media-tool runs (newest first).
class ExportHistoryScreen extends StatefulWidget {
  const ExportHistoryScreen({super.key});

  @override
  State<ExportHistoryScreen> createState() => _ExportHistoryScreenState();
}

class _ExportHistoryScreenState extends State<ExportHistoryScreen> {
  late Future<List<ExportRecord>> _rows = _load();

  Future<List<ExportRecord>> _load() =>
      ServicesScope.of(context).exportHistory.recent(limit: 100);

  Future<void> _clear() async {
    await ServicesScope.of(context).exportHistory.clear();
    if (mounted) setState(() => _rows = _load());
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(s.t('history.title')),
        actions: [
          IconButton(
            tooltip: s.t('history.clear'),
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: _clear,
          ),
        ],
      ),
      body: FutureBuilder<List<ExportRecord>>(
        future: _rows,
        builder: (context, snap) {
          final rows = snap.data;
          if (rows == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (rows.isEmpty) {
            return Padding(
              padding: const EdgeInsets.all(VroqSpacing.lg),
              child: VroqEmptyState(
                icon: Icons.history,
                title: s.t('history.title'),
                message: s.t('history.empty'),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(VroqSpacing.lg),
            itemCount: rows.length,
            separatorBuilder: (_, __) => const SizedBox(height: VroqSpacing.sm),
            itemBuilder: (context, i) {
              final r = rows[i];
              final (icon, color) = switch (r.status) {
                ExportStatus.done => (Icons.check_circle, VroqColors.success),
                ExportStatus.cancelled => (Icons.cancel_outlined, VroqColors.grey),
                ExportStatus.failed => (Icons.error_outline, VroqColors.red),
              };
              final what = r.preset.startsWith('tool:')
                  ? s.t('tools.${r.preset.substring(5)}')
                  : r.preset.toUpperCase();
              return VroqPanel(
                child: Row(
                  children: [
                    Icon(icon, color: color),
                    const SizedBox(width: VroqSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(r.fileName,
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          Text(
                            '$what · ${s.t('history.status.${r.status.name}')} · ${formatDateTime(r.createdAt)}',
                            style: const TextStyle(
                                color: VroqColors.grey, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}
