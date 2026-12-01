import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';

import '../../app/services.dart';
import '../../app/shell.dart';
import '../../core/format.dart';
import '../../data/app_database.dart';
import '../../domain/update_service.dart';
import '../settings/settings_screen.dart';
import '../../l10n/strings.dart';
import '../common/project_actions.dart';
import '../common/project_tile.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final services = ServicesScope.of(context);
    final projects = services.projects;

    return Scaffold(
      appBar: AppBar(
        title: const Text.rich(
          TextSpan(children: [
            TextSpan(
                text: 'VROQ',
                style: TextStyle(
                    color: VroqColors.red, fontWeight: FontWeight.w900)),
            TextSpan(text: ' STUDIO'),
          ]),
        ),
      ),
      body: ListenableBuilder(
        listenable: projects,
        builder: (context, _) {
          // Index is already sorted by last-modified; take recent-first.
          final recent = [...projects.projects]..sort((a, b) =>
              (b.lastOpenedAt ?? b.modifiedAt)
                  .compareTo(a.lastOpenedAt ?? a.modifiedAt));
          return ListView(
            padding: const EdgeInsets.fromLTRB(
                VroqSpacing.lg, VroqSpacing.sm, VroqSpacing.lg, VroqSpacing.xl),
            children: [
              ListenableBuilder(
                listenable: services.updates,
                builder: (context, _) {
                  final u = services.updates.update;
                  if (services.updates.phase != UpdatePhase.available ||
                      u == null) {
                    return const SizedBox.shrink();
                  }
                  return Padding(
                    padding: const EdgeInsets.only(bottom: VroqSpacing.md),
                    child: VroqPanel(
                      onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                              builder: (_) => const SettingsScreen())),
                      child: Row(
                        children: [
                          const Icon(Icons.system_update,
                              color: VroqColors.red),
                          const SizedBox(width: VroqSpacing.md),
                          Expanded(
                            child: Text(
                              '${s.t('update.banner')} — ${u.title}',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600),
                            ),
                          ),
                          const Icon(Icons.chevron_right,
                              color: VroqColors.grey),
                        ],
                      ),
                    ),
                  );
                },
              ),
              SizedBox(
                height: 56,
                child: FilledButton.icon(
                  onPressed: () => createProjectFlow(context),
                  icon: const Icon(Icons.add),
                  label: Text(s.t('home.newProject'),
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w700)),
                ),
              ),
              VroqSectionHeader(
                s.t('home.recent'),
                trailing: recent.isEmpty
                    ? null
                    : TextButton(
                        onPressed: () =>
                            AppShell.goTo(context, AppTab.projects),
                        child: Text(s.t('home.seeAll')),
                      ),
              ),
              if (recent.isEmpty)
                VroqPanel(
                  child: Text(s.t('home.noRecent'),
                      style: const TextStyle(color: VroqColors.textSecondary)),
                )
              else
                for (final p in recent.take(4)) ProjectTile(project: p),
              VroqSectionHeader(s.t('home.storage')),
              VroqPanel(
                child: FutureBuilder<int>(
                  // Re-evaluated whenever the project list changes.
                  future: projects.storageUsedBytes(),
                  builder: (context, snap) => _row(
                    Icons.sd_storage_outlined,
                    s.t('settings.projectsSize'),
                    snap.hasData ? formatBytes(snap.data!) : '…',
                  ),
                ),
              ),
              VroqSectionHeader(s.t('home.status')),
              VroqPanel(
                child: Column(
                  children: [
                    _status(
                      s.t('status.db'),
                      s.t('status.dbValue',
                          {'v': '${AppDatabase.schemaVersion}'}),
                      true,
                    ),
                    const Divider(height: VroqSpacing.xl),
                    _status(
                      s.t('status.core'),
                      services.core.isAvailable
                          ? s.t('status.coreValue', {
                              'v': services.core.version,
                              'abi': '${services.core.abiVersion}',
                            })
                          : s.t('status.coreMissing',
                              {'e': services.core.loadError ?? '?'}),
                      services.core.isAvailable,
                    ),
                    const Divider(height: VroqSpacing.xl),
                    Row(
                      children: [
                        const Icon(Icons.wifi_off,
                            size: 18, color: VroqColors.grey),
                        const SizedBox(width: VroqSpacing.md),
                        Expanded(
                          child: Text(s.t('status.offline'),
                              style: const TextStyle(
                                  color: VroqColors.textSecondary)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  static Widget _row(IconData icon, String label, String value) => Row(
        children: [
          Icon(icon, size: 18, color: VroqColors.grey),
          const SizedBox(width: VroqSpacing.md),
          Expanded(child: Text(label)),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
        ],
      );

  static Widget _status(String label, String value, bool ok) => Row(
        children: [
          VroqStatusDot(ok: ok),
          const SizedBox(width: VroqSpacing.md),
          Expanded(child: Text(label)),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: const TextStyle(color: VroqColors.textSecondary),
            ),
          ),
        ],
      );
}
