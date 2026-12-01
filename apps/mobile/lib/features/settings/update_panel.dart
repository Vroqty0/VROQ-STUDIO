import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';

import '../../app/services.dart';
import '../../core/build_info.dart';
import '../../core/format.dart';
import '../../domain/update_service.dart';
import '../../l10n/strings.dart';

/// Settings section for in-app updates. All logic lives in UpdateService.
class UpdatePanel extends StatelessWidget {
  const UpdatePanel({super.key});

  static String errorText(S s, String? e) => switch (e) {
        'no_release' => s.t('update.err.no_release'),
        'checksum_mismatch' => s.t('update.err.checksum_mismatch'),
        'core_unavailable' => s.t('update.err.core_unavailable'),
        _ => s.t('update.err.generic', {'e': e ?? '?'}),
      };

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final services = ServicesScope.of(context);
    final svc = services.updates;

    return VroqPanel(
      child: ListenableBuilder(
        listenable: svc,
        builder: (context, _) {
          final u = svc.update;
          final children = <Widget>[
            Row(
              children: [
                Expanded(
                  child: Text(s.t('update.current'),
                      style: const TextStyle(color: VroqColors.grey)),
                ),
                Text('${BuildInfo.version} (#${BuildInfo.buildNumber})'),
              ],
            ),
          ];

          if (svc.phase == UpdatePhase.disabled) {
            children.addAll([
              const SizedBox(height: VroqSpacing.md),
              Text(s.t('update.disabled'),
                  style: const TextStyle(color: VroqColors.textSecondary)),
            ]);
            return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children);
          }

          children.add(ValueListenableBuilder<bool>(
            valueListenable: services.autoUpdateCheck,
            builder: (context, auto, _) => SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(s.t('update.auto')),
              subtitle: Text(s.t('update.privacy'),
                  style: const TextStyle(
                      color: VroqColors.grey, fontSize: 12)),
              value: auto,
              onChanged: services.setAutoUpdateCheck,
            ),
          ));

          String? status;
          Color statusColor = VroqColors.textSecondary;
          switch (svc.phase) {
            case UpdatePhase.checking:
              status = s.t('update.checking');
            case UpdatePhase.upToDate:
              status = s.t('update.upToDate');
              statusColor = VroqColors.success;
            case UpdatePhase.available:
              status = s.t('update.available', {'name': u?.title ?? ''});
              statusColor = VroqColors.textPrimary;
            case UpdatePhase.downloading:
              status = s.t('update.downloading',
                  {'pct': (svc.progress * 100).toStringAsFixed(0)});
            case UpdatePhase.verifying:
              status = s.t('update.verifying');
            case UpdatePhase.installing:
              status = s.t('update.installing');
            case UpdatePhase.needsPermission:
              status = s.t('update.needsPermission');
              statusColor = VroqColors.warning;
            case UpdatePhase.error:
              status = errorText(s, svc.error);
              statusColor = VroqColors.red;
            case UpdatePhase.idle:
            case UpdatePhase.disabled:
              status = null;
          }

          if (status != null) {
            children.addAll([
              const SizedBox(height: VroqSpacing.sm),
              Text(status, style: TextStyle(color: statusColor)),
            ]);
          }
          if (svc.phase == UpdatePhase.downloading) {
            children.addAll([
              const SizedBox(height: VroqSpacing.sm),
              LinearProgressIndicator(
                value: svc.progress,
                color: VroqColors.red,
                backgroundColor: VroqColors.outline,
              ),
            ]);
          }
          if (u != null && svc.phase == UpdatePhase.available) {
            if (u.notes.trim().isNotEmpty) {
              children.addAll([
                const SizedBox(height: VroqSpacing.sm),
                Text(u.notes.trim(),
                    maxLines: 6,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: VroqColors.grey, fontSize: 13)),
              ]);
            }
            children.addAll([
              const SizedBox(height: VroqSpacing.md),
              FilledButton.icon(
                onPressed: svc.downloadAndInstall,
                icon: const Icon(Icons.system_update),
                label: Text(
                    '${s.t('update.install')} (${formatBytes(u.apkSize)})'),
              ),
            ]);
          }
          if (svc.phase == UpdatePhase.needsPermission) {
            children.addAll([
              const SizedBox(height: VroqSpacing.md),
              OutlinedButton(
                onPressed: svc.openInstallSettings,
                child: Text(s.t('update.openSettings')),
              ),
              const SizedBox(height: VroqSpacing.sm),
              FilledButton(
                onPressed: svc.retryInstall,
                child: Text(s.t('update.retryInstall')),
              ),
            ]);
          }
          children.addAll([
            const SizedBox(height: VroqSpacing.md),
            OutlinedButton.icon(
              onPressed: svc.isBusy ? null : svc.check,
              icon: const Icon(Icons.refresh),
              label: Text(s.t('update.check')),
            ),
          ]);

          return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children);
        },
      ),
    );
  }
}
