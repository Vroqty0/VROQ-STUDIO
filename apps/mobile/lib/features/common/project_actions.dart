import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:project_format/project_format.dart';

import '../../app/services.dart';
import '../../app/shell.dart';
import '../../l10n/strings.dart';

/// UI flows shared by Home and Projects. They gather input and call
/// ProjectService; no file or database logic lives here.

String? nameErrorText(S s, String value) =>
    switch (validateProjectName(value)) {
      ProjectNameError.empty => s.t('name.empty'),
      ProjectNameError.tooLong => s.t('name.tooLong'),
      ProjectNameError.invalidCharacters => s.t('name.invalid'),
      null => null,
    };

void showMessage(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

void showError(BuildContext context, Object error) {
  showMessage(context, '${S.of(context).t('error.title')}: $error');
}

Future<void> openProjectInEditor(BuildContext context, String id) async {
  final services = ServicesScope.of(context);
  final s = S.of(context);
  try {
    final r = await services.projects.open(id);
    if (!context.mounted) return;
    if (r.recoveredFromBackup) showMessage(context, s.t('projects.recovered'));
    AppShell.goTo(context, AppTab.editor);
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

Future<void> createProjectFlow(BuildContext context) async {
  final services = ServicesScope.of(context);
  final s = S.of(context);
  final result = await showModalBottomSheet<_NewProject>(
    context: context,
    isScrollControlled: true,
    backgroundColor: VroqColors.charcoal,
    showDragHandle: true,
    builder: (_) => _CreateProjectSheet(
      strings: s,
      defaultName:
          s.t('create.defaultName', {'n': '${services.projects.projects.length + 1}'}),
    ),
  );
  if (result == null || !context.mounted) return;
  try {
    final m = await services.projects.create(
      name: result.name,
      timeline: TimelineSettings.forPreset(result.aspect, fps: result.fps),
    );
    if (!context.mounted) return;
    showMessage(context, s.t('projects.created'));
    await openProjectInEditor(context, m.id);
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

Future<void> renameProjectFlow(
    BuildContext context, String id, String currentName) async {
  final services = ServicesScope.of(context);
  final s = S.of(context);
  final name = await showDialog<String>(
    context: context,
    builder: (_) => _NameDialog(
      strings: s,
      title: s.t('common.rename'),
      initial: currentName,
    ),
  );
  if (name == null || name.trim() == currentName || !context.mounted) return;
  try {
    await services.projects.rename(id, name);
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

Future<void> duplicateProjectFlow(
    BuildContext context, String id, String name) async {
  final services = ServicesScope.of(context);
  final s = S.of(context);
  var newName = '$name ${s.t('projects.copySuffix')}';
  if (newName.length > kMaxProjectNameLength) {
    newName = newName.substring(0, kMaxProjectNameLength);
  }
  try {
    await services.projects.duplicate(id, newName);
    if (context.mounted) showMessage(context, s.t('projects.duplicated'));
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

Future<void> deleteProjectFlow(
    BuildContext context, String id, String name) async {
  final services = ServicesScope.of(context);
  final s = S.of(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: VroqColors.surface,
      title: Text(s.t('projects.deleteTitle')),
      content: Text(s.t('projects.deleteMsg', {'name': name})),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(s.t('common.cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(s.t('common.delete')),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  try {
    await services.projects.delete(id);
    if (context.mounted) showMessage(context, s.t('projects.deleted'));
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

// ---------------------------------------------------------------------------

class _NewProject {
  const _NewProject(this.name, this.aspect, this.fps);
  final String name;
  final AspectPreset aspect;
  final int fps;
}

const _presets = [
  AspectPreset.portrait9x16,
  AspectPreset.landscape16x9,
  AspectPreset.square1x1,
  AspectPreset.portrait4x5,
];

class _CreateProjectSheet extends StatefulWidget {
  const _CreateProjectSheet({required this.strings, required this.defaultName});

  final S strings;
  final String defaultName;

  @override
  State<_CreateProjectSheet> createState() => _CreateProjectSheetState();
}

class _CreateProjectSheetState extends State<_CreateProjectSheet> {
  late final TextEditingController _name =
      TextEditingController(text: widget.defaultName);
  AspectPreset _aspect = AspectPreset.portrait9x16;
  int _fps = 30;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final err = nameErrorText(widget.strings, _name.text);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.pop(context, _NewProject(_name.text.trim(), _aspect, _fps));
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;
    return Padding(
      padding: EdgeInsets.only(
        left: VroqSpacing.lg,
        right: VroqSpacing.lg,
        bottom: MediaQuery.of(context).viewInsets.bottom + VroqSpacing.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(s.t('create.title'),
              style:
                  const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: VroqSpacing.lg),
          TextField(
            controller: _name,
            autofocus: true,
            maxLength: kMaxProjectNameLength,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            decoration: InputDecoration(
              labelText: s.t('create.name'),
              errorText: _error,
              filled: true,
              fillColor: VroqColors.surface,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: VroqSpacing.md),
          Text(s.t('create.aspect'),
              style: const TextStyle(color: VroqColors.textSecondary)),
          const SizedBox(height: VroqSpacing.sm),
          Wrap(
            spacing: VroqSpacing.sm,
            runSpacing: VroqSpacing.sm,
            children: [
              for (final p in _presets)
                ChoiceChip(
                  label: Text('${p.id}  ${p.defaultWidth}×${p.defaultHeight}'),
                  selected: _aspect == p,
                  onSelected: (_) => setState(() => _aspect = p),
                ),
            ],
          ),
          const SizedBox(height: VroqSpacing.lg),
          Text(s.t('create.fps'),
              style: const TextStyle(color: VroqColors.textSecondary)),
          const SizedBox(height: VroqSpacing.sm),
          Wrap(
            spacing: VroqSpacing.sm,
            children: [
              for (final f in const [24, 25, 30, 60])
                ChoiceChip(
                  label: Text('$f fps'),
                  selected: _fps == f,
                  onSelected: (_) => setState(() => _fps = f),
                ),
            ],
          ),
          const SizedBox(height: VroqSpacing.xl),
          FilledButton(onPressed: _submit, child: Text(s.t('common.create'))),
        ],
      ),
    );
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.strings,
    required this.title,
    required this.initial,
  });

  final S strings;
  final String title;
  final String initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final TextEditingController _c =
      TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _submit() {
    final err = nameErrorText(widget.strings, _c.text);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.pop(context, _c.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;
    return AlertDialog(
      backgroundColor: VroqColors.surface,
      title: Text(widget.title),
      content: TextField(
        controller: _c,
        autofocus: true,
        maxLength: kMaxProjectNameLength,
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(errorText: _error),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s.t('common.cancel')),
        ),
        FilledButton(onPressed: _submit, child: Text(s.t('common.save'))),
      ],
    );
  }
}
