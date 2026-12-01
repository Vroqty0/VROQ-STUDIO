import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';

import '../../app/services.dart';
import '../../core/build_info.dart';
import '../../core/format.dart';
import '../../l10n/strings.dart';
import '../common/project_actions.dart';
import 'update_panel.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  static const String appVersion = BuildInfo.version;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  Future<int>? _size;
  bool _rescanning = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _size ??= ServicesScope.of(context).projects.storageUsedBytes();
  }

  Future<void> _rescan() async {
    final services = ServicesScope.of(context);
    final s = S.of(context);
    setState(() => _rescanning = true);
    try {
      final n = await services.projects.rescan();
      if (!mounted) return;
      setState(() => _size = services.projects.storageUsedBytes());
      showMessage(context, s.t('settings.rescanDone', {'n': '$n'}));
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _rescanning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final services = ServicesScope.of(context);
    final lang = services.language;

    return Scaffold(
      appBar: AppBar(title: Text(s.t('settings.title'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
            VroqSpacing.lg, 0, VroqSpacing.lg, VroqSpacing.xl),
        children: [
          VroqSectionHeader(s.t('update.title')),
          const UpdatePanel(),
          VroqSectionHeader(s.t('settings.language')),
          VroqPanel(
            child: ListenableBuilder(
              listenable: lang,
              builder: (context, _) => Wrap(
                spacing: VroqSpacing.sm,
                children: [
                  for (final l in AppLanguage.values)
                    ChoiceChip(
                      label: Text(l.label),
                      selected: lang.language == l,
                      onSelected: (_) => lang.select(l),
                    ),
                ],
              ),
            ),
          ),
          VroqSectionHeader(s.t('settings.storage')),
          VroqPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(s.t('settings.projectsSize'))),
                    FutureBuilder<int>(
                      future: _size,
                      builder: (context, snap) => Text(
                        snap.hasData ? formatBytes(snap.data!) : '…',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: VroqSpacing.md),
                OutlinedButton.icon(
                  onPressed: _rescanning ? null : _rescan,
                  icon: _rescanning
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.refresh),
                  label: Text(s.t('settings.rescan')),
                ),
              ],
            ),
          ),
          VroqSectionHeader(s.t('settings.privacy')),
          VroqPanel(
            child: Text(s.t('settings.privacyText'),
                style: const TextStyle(color: VroqColors.textSecondary)),
          ),
          VroqSectionHeader(s.t('settings.about')),
          VroqPanel(
            child: Column(
              children: [
                _kv(s.t('settings.version'), SettingsScreen.appVersion),
                _kv(
                  s.t('status.core'),
                  services.core.isAvailable
                      ? 'v${services.core.version}'
                      : (services.core.loadError ?? '—'),
                ),
                _kv(s.t('status.db'), services.rootDir.path),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
                child:
                    Text(k, style: const TextStyle(color: VroqColors.grey))),
            const SizedBox(width: VroqSpacing.md),
            Flexible(child: Text(v, textAlign: TextAlign.end)),
          ],
        ),
      );
}
