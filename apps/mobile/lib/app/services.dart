import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:project_format/project_format.dart';

import '../core/rust_core.dart';
import '../data/app_database.dart';
import '../data/export_history_repository.dart';
import '../data/project_index_repository.dart';
import '../domain/media_import_service.dart';
import '../domain/project_service.dart';
import '../domain/update_service.dart';
import '../l10n/strings.dart';
import '../platform/export_bridge.dart';
import '../platform/media_bridge.dart';
import '../platform/player_bridge.dart';
import '../platform/tools_bridge.dart';
import '../platform/youtube_bridge.dart';

/// Holds the selected UI language and persists it.
class LanguageController extends ChangeNotifier {
  LanguageController(this._db, this._language);

  final AppDatabase _db;
  AppLanguage _language;

  AppLanguage get language => _language;

  static const String prefKey = 'ui.language';

  Future<void> select(AppLanguage l) async {
    if (l == _language) return;
    _language = l;
    notifyListeners();
    await _db.setPreference(prefKey, l.code);
  }
}

/// Composition root: every dependency is created here and injected
/// downwards (no globals, no service locator).
class AppServices {
  AppServices._({
    required this.rootDir,
    required this.database,
    required this.core,
    required this.projects,
    required this.language,
    required this.updates,
    required this.autoUpdateCheck,
    required this.media,
    required this.player,
    required this.exporter,
    required this.exportHistory,
    required this.tools,
    required this.youtube,
  });

  final Directory rootDir;
  final AppDatabase database;
  final RustCore core;
  final ProjectService projects;
  final LanguageController language;
  final UpdateService updates;
  final MediaImportService media;

  /// Native preview player ("vroq/player"); unsupported off Android.
  final PlayerBridge player;

  /// Native MP4 exporter ("vroq/export"); unsupported off Android.
  final ExportBridge exporter;

  /// Log of exports and media-tool runs (`export_history` table).
  final ExportHistoryRepository exportHistory;

  /// Native media tools ("vroq/tools"); unsupported off Android.
  final ToolsBridge tools;

  /// YouTube / Instagram to MP4/M4A + gallery ("vroq/youtube"); unsupported off Android.
  final YoutubeBridge youtube;

  /// Whether the app checks GitHub Releases for updates on start.
  final ValueNotifier<bool> autoUpdateCheck;

  static const String autoUpdatePrefKey = 'updates.auto';

  Future<void> setAutoUpdateCheck(bool value) async {
    autoUpdateCheck.value = value;
    await database.setPreference(autoUpdatePrefKey, value ? '1' : '0');
  }

  static Future<AppServices> init() async {
    final docs = await getApplicationDocumentsDirectory();
    final root = Directory(p.join(docs.path, 'VROQ'));
    await root.create(recursive: true);

    final db = await AppDatabase.open(p.join(root.path, 'vroq.db'));
    final core = RustCore.load();
    final store = ProjectStore(Directory(p.join(root.path, 'projects')));
    final projects = ProjectService(
      store: store,
      index: ProjectIndexRepository(db.db),
      core: core,
    );
    // Disk is the source of truth; make the index match it on every start.
    await projects.rescan();

    final saved = await db.getPreference(LanguageController.prefKey);
    final language = LanguageController(
      db,
      saved != null ? AppLanguage.fromCode(saved) : _deviceLanguage(),
    );

    final updates = UpdateService(core: core);
    final auto = (await db.getPreference(autoUpdatePrefKey)) != '0';
    if (auto) {
      // Fire-and-forget; failures only show up on the Settings screen.
      unawaited(updates.check());
    }

    final media = MediaImportService(
      bridge: Platform.isAndroid
          ? AndroidMediaBridge()
          : const UnsupportedMediaBridge(),
      projects: projects,
      core: core,
    );

    return AppServices._(
      rootDir: root,
      database: db,
      core: core,
      projects: projects,
      language: language,
      updates: updates,
      autoUpdateCheck: ValueNotifier<bool>(auto),
      media: media,
      player: Platform.isAndroid
          ? AndroidPlayerBridge()
          : const UnsupportedPlayerBridge(),
      exporter: Platform.isAndroid
          ? AndroidExportBridge()
          : const UnsupportedExportBridge(),
      exportHistory: ExportHistoryRepository(db.db),
      tools: Platform.isAndroid
          ? AndroidToolsBridge()
          : const UnsupportedToolsBridge(),
      youtube: Platform.isAndroid
          ? AndroidYoutubeBridge()
          : const UnsupportedYoutubeBridge(),
    );
  }

  static AppLanguage _deviceLanguage() {
    final code =
        WidgetsBinding.instance.platformDispatcher.locale.languageCode;
    return code == 'tr' ? AppLanguage.tr : AppLanguage.en;
  }
}

/// Makes [AppServices] available to the widget tree.
class ServicesScope extends InheritedWidget {
  const ServicesScope({super.key, required this.services, required super.child});

  final AppServices services;

  static AppServices of(BuildContext context) {
    final s = context.getInheritedWidgetOfExactType<ServicesScope>();
    assert(s != null, 'ServicesScope missing');
    return s!.services;
  }

  @override
  bool updateShouldNotify(ServicesScope oldWidget) =>
      oldWidget.services != services;
}
