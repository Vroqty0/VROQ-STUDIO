import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';

import '../../app/services.dart';
import '../../l10n/strings.dart';
import '../common/project_actions.dart';
import '../common/project_tile.dart';

class ProjectsScreen extends StatelessWidget {
  const ProjectsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final service = ServicesScope.of(context).projects;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('projects.title'))),
      floatingActionButton: FloatingActionButton(
        backgroundColor: VroqColors.red,
        foregroundColor: Colors.white,
        tooltip: s.t('home.newProject'),
        onPressed: () => createProjectFlow(context),
        child: const Icon(Icons.add),
      ),
      body: ListenableBuilder(
        listenable: service,
        builder: (context, _) {
          final items = service.projects;
          final bad = service.unreadable;
          if (items.isEmpty && bad.isEmpty) {
            return VroqEmptyState(
              icon: Icons.folder_open,
              title: s.t('projects.empty.title'),
              message: s.t('projects.empty.msg'),
              action: FilledButton.icon(
                onPressed: () => createProjectFlow(context),
                icon: const Icon(Icons.add),
                label: Text(s.t('home.newProject')),
              ),
            );
          }
          return RefreshIndicator(
            color: VroqColors.red,
            onRefresh: service.rescan,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                  VroqSpacing.lg, VroqSpacing.sm, VroqSpacing.lg, 96),
              children: [
                for (final p in items) ProjectTile(project: p),
                for (final id in bad)
                  Padding(
                    padding: const EdgeInsets.only(bottom: VroqSpacing.sm),
                    child: VroqPanel(
                      child: Row(
                        children: [
                          const Icon(Icons.warning_amber,
                              color: VroqColors.warning),
                          const SizedBox(width: VroqSpacing.md),
                          Expanded(
                            child: Text(
                              s.t('projects.corrupt',
                                  {'id': id.substring(0, 8)}),
                              style: const TextStyle(
                                  color: VroqColors.textSecondary),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
