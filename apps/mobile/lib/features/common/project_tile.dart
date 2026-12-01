import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../data/project_index_repository.dart';
import '../../l10n/strings.dart';
import 'project_actions.dart';

enum _Action { open, rename, duplicate, delete }

class ProjectTile extends StatelessWidget {
  const ProjectTile({super.key, required this.project});

  final ProjectSummary project;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final p = project;
    final portrait = p.height >= p.width;
    return Padding(
      padding: const EdgeInsets.only(bottom: VroqSpacing.sm),
      child: VroqPanel(
        padding: const EdgeInsets.fromLTRB(
            VroqSpacing.md, VroqSpacing.md, VroqSpacing.xs, VroqSpacing.md),
        onTap: () => openProjectInEditor(context, p.id),
        child: Row(
          children: [
            Container(
              width: portrait ? 36 : 56,
              height: portrait ? 56 : 36,
              decoration: BoxDecoration(
                color: VroqColors.black,
                border: Border.all(color: VroqColors.outline),
                borderRadius: BorderRadius.circular(4),
              ),
              alignment: Alignment.center,
              child: Text(
                p.aspect,
                style: const TextStyle(fontSize: 10, color: VroqColors.grey),
              ),
            ),
            const SizedBox(width: VroqSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    p.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${p.width}×${p.height} · ${p.fpsLabel}',
                    style: const TextStyle(
                        color: VroqColors.textSecondary, fontSize: 13),
                  ),
                  Text(
                    s.t('projects.modified',
                        {'date': formatDateTime(p.modifiedAt)}),
                    style:
                        const TextStyle(color: VroqColors.grey, fontSize: 12),
                  ),
                ],
              ),
            ),
            PopupMenuButton<_Action>(
              icon: const Icon(Icons.more_vert, color: VroqColors.grey),
              color: VroqColors.surfaceHigh,
              onSelected: (a) {
                switch (a) {
                  case _Action.open:
                    openProjectInEditor(context, p.id);
                  case _Action.rename:
                    renameProjectFlow(context, p.id, p.name);
                  case _Action.duplicate:
                    duplicateProjectFlow(context, p.id, p.name);
                  case _Action.delete:
                    deleteProjectFlow(context, p.id, p.name);
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                    value: _Action.open, child: Text(s.t('projects.open'))),
                PopupMenuItem(
                    value: _Action.rename, child: Text(s.t('common.rename'))),
                PopupMenuItem(
                    value: _Action.duplicate,
                    child: Text(s.t('projects.duplicate'))),
                PopupMenuItem(
                  value: _Action.delete,
                  child: Text(s.t('common.delete'),
                      style: const TextStyle(color: VroqColors.red)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
