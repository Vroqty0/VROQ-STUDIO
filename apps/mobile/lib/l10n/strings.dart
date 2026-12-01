import 'package:flutter/widgets.dart';

/// Supported UI languages. Built in from day one (see spec B2.5).
enum AppLanguage {
  tr('tr', 'Türkçe'),
  en('en', 'English');

  const AppLanguage(this.code, this.label);
  final String code;
  final String label;

  static AppLanguage fromCode(String? code) => AppLanguage.values
      .firstWhere((l) => l.code == code, orElse: () => AppLanguage.tr);
}

/// Lightweight string table. Keys missing in a language fall back to English,
/// then to the key itself (a unit test checks both tables are complete).
class S {
  const S(this.language);
  final AppLanguage language;

  static S of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<StringsScope>();
    return scope?.strings ?? const S(AppLanguage.tr);
  }

  String t(String key, [Map<String, String> args = const {}]) {
    var s = tables[language.code]![key] ?? tables['en']![key] ?? key;
    args.forEach((k, v) => s = s.replaceAll('{$k}', v));
    return s;
  }

  static const Map<String, Map<String, String>> tables = {
    'en': {
      'app.name': 'VROQ STUDIO',
      'nav.home': 'Home',
      'nav.projects': 'Projects',
      'nav.editor': 'Editor',
      'nav.tools': 'Tools',
      'nav.more': 'More',
      'common.cancel': 'Cancel',
      'common.save': 'Save',
      'common.delete': 'Delete',
      'common.create': 'Create',
      'common.rename': 'Rename',
      'common.retry': 'Retry',
      'common.ok': 'OK',
      'home.newProject': 'New project',
      'home.recent': 'Recent projects',
      'home.noRecent': 'No projects yet. Create your first one.',
      'home.seeAll': 'See all',
      'home.status': 'Application status',
      'home.storage': 'Project storage',
      'status.db': 'Local database',
      'status.dbValue': 'SQLite schema v{v}',
      'status.core': 'Rust core',
      'status.coreValue': 'v{v} (ABI {abi})',
      'status.coreMissing': 'Not loaded: {e}',
      'status.offline': 'Works offline. No account, no cloud.',
      'projects.title': 'Projects',
      'projects.empty.title': 'No projects',
      'projects.empty.msg':
          'Projects are stored only on this device. Create one to begin.',
      'projects.open': 'Open in editor',
      'projects.duplicate': 'Duplicate',
      'projects.copySuffix': '(copy)',
      'projects.deleteTitle': 'Delete project?',
      'projects.deleteMsg':
          '"{name}" and its project folder will be removed from this device. Media outside the project folder is not touched. This cannot be undone.',
      'projects.deleted': 'Project deleted',
      'projects.created': 'Project created',
      'projects.duplicated': 'Project duplicated',
      'projects.recovered':
          'The project file was damaged and was restored from its last backup.',
      'projects.corrupt': 'Unreadable project ({id})',
      'projects.modified': 'Edited {date}',
      'create.title': 'New project',
      'create.name': 'Project name',
      'create.defaultName': 'Project {n}',
      'create.aspect': 'Aspect ratio',
      'create.fps': 'Frame rate',
      'name.empty': 'Enter a name.',
      'name.tooLong': 'Name is too long (max 80).',
      'name.invalid': 'Name contains invalid characters.',
      'editor.none.title': 'No project open',
      'editor.none.msg': 'Open a project from Projects or create a new one.',
      'editor.timeline': 'Timeline',
      'editor.resolution': 'Resolution',
      'editor.fps': 'Frame rate',
      'editor.duration': 'Duration',
      'editor.tracks': 'Tracks',
      'editor.integrity': 'Manifest SHA-256',
      'editor.integrityUnavailable': 'Unavailable (Rust core not loaded)',
      'editor.saved': 'Saved',
      'editor.close': 'Close project',
      'editor.phase':
          'Media import, playback and timeline editing arrive in Phase 2–3. Project settings below are fully functional and saved to disk.',
      'track.video': 'Video',
      'track.audio': 'Audio',
      'track.text': 'Text',
      'track.subtitle': 'Subtitle',
      'track.overlay': 'Overlay',
      'tools.title': 'Media Tools',
      'more.title': 'More',
      'more.ai': 'AI Integrations',
      'more.publisher': 'Social Publisher',
      'more.settings': 'Settings',
      'phase.title': 'Not available yet',
      'phase.msg':
          'This module is planned for Phase {n}. It is intentionally not shown as working until it really works.',
      'settings.title': 'Settings',
      'settings.language': 'Language',
      'settings.storage': 'Storage',
      'settings.projectsSize': 'Projects on this device',
      'settings.rescan': 'Rebuild project index',
      'settings.rescanDone': 'Index rebuilt: {n} projects',
      'settings.privacy': 'Privacy',
      'settings.privacyText':
          'VROQ STUDIO works fully offline. Projects and media stay on this device. Nothing is uploaded and no telemetry is collected. External services (AI, social publishing) will only be used after you configure them and confirm each transfer.',
      'settings.about': 'About',
      'settings.version': 'App version',
      'error.title': 'Something went wrong',
      'update.title': 'App updates',
      'update.current': 'Installed version',
      'update.auto': 'Check automatically on start',
      'update.check': 'Check for updates',
      'update.checking': 'Checking…',
      'update.upToDate': 'You have the latest version.',
      'update.available': 'New version available: {name}',
      'update.install': 'Download and install',
      'update.downloading': 'Downloading… {pct}%',
      'update.verifying': 'Verifying integrity (SHA-256)…',
      'update.installing': 'Opening the Android installer…',
      'update.needsPermission':
          'Android needs permission for VROQ STUDIO to install updates. Allow it, then come back and tap Install.',
      'update.openSettings': 'Open permission settings',
      'update.retryInstall': 'Install',
      'update.disabled':
          'Updates are only available in builds produced by the release pipeline.',
      'update.err.no_release':
          'No published release found. The repository must be public and have at least one release.',
      'update.err.checksum_mismatch':
          'The download failed the integrity check and was deleted. Nothing was installed.',
      'update.err.core_unavailable':
          'Rust core is not loaded, so the download cannot be verified. Update blocked.',
      'update.err.generic': 'Update failed: {e}',
      'update.banner': 'Update available',
      'update.privacy':
          'The update check contacts GitHub (api.github.com). No project data is sent.',
    },
    'tr': {
      'app.name': 'VROQ STUDIO',
      'nav.home': 'Ana Sayfa',
      'nav.projects': 'Projeler',
      'nav.editor': 'Editör',
      'nav.tools': 'Araçlar',
      'nav.more': 'Daha Fazla',
      'common.cancel': 'İptal',
      'common.save': 'Kaydet',
      'common.delete': 'Sil',
      'common.create': 'Oluştur',
      'common.rename': 'Yeniden adlandır',
      'common.retry': 'Tekrar dene',
      'common.ok': 'Tamam',
      'home.newProject': 'Yeni proje',
      'home.recent': 'Son projeler',
      'home.noRecent': 'Henüz proje yok. İlkini oluştur.',
      'home.seeAll': 'Tümü',
      'home.status': 'Uygulama durumu',
      'home.storage': 'Proje depolama',
      'status.db': 'Yerel veritabanı',
      'status.dbValue': 'SQLite şema v{v}',
      'status.core': 'Rust çekirdeği',
      'status.coreValue': 'v{v} (ABI {abi})',
      'status.coreMissing': 'Yüklenmedi: {e}',
      'status.offline': 'Çevrimdışı çalışır. Hesap ve bulut gerekmez.',
      'projects.title': 'Projeler',
      'projects.empty.title': 'Proje yok',
      'projects.empty.msg':
          'Projeler yalnızca bu cihazda saklanır. Başlamak için bir tane oluştur.',
      'projects.open': 'Editörde aç',
      'projects.duplicate': 'Çoğalt',
      'projects.copySuffix': '(kopya)',
      'projects.deleteTitle': 'Proje silinsin mi?',
      'projects.deleteMsg':
          '"{name}" ve proje klasörü bu cihazdan kaldırılacak. Proje klasörü dışındaki medyaya dokunulmaz. Bu işlem geri alınamaz.',
      'projects.deleted': 'Proje silindi',
      'projects.created': 'Proje oluşturuldu',
      'projects.duplicated': 'Proje çoğaltıldı',
      'projects.recovered':
          'Proje dosyası hasarlıydı ve son yedekten geri yüklendi.',
      'projects.corrupt': 'Okunamayan proje ({id})',
      'projects.modified': 'Düzenlendi: {date}',
      'create.title': 'Yeni proje',
      'create.name': 'Proje adı',
      'create.defaultName': 'Proje {n}',
      'create.aspect': 'En-boy oranı',
      'create.fps': 'Kare hızı',
      'name.empty': 'Bir ad gir.',
      'name.tooLong': 'Ad çok uzun (en fazla 80).',
      'name.invalid': 'Ad geçersiz karakter içeriyor.',
      'editor.none.title': 'Açık proje yok',
      'editor.none.msg': 'Projeler sekmesinden bir proje aç ya da yeni oluştur.',
      'editor.timeline': 'Zaman çizelgesi',
      'editor.resolution': 'Çözünürlük',
      'editor.fps': 'Kare hızı',
      'editor.duration': 'Süre',
      'editor.tracks': 'Kanallar',
      'editor.integrity': 'Manifest SHA-256',
      'editor.integrityUnavailable': 'Kullanılamıyor (Rust çekirdeği yüklenmedi)',
      'editor.saved': 'Kaydedildi',
      'editor.close': 'Projeyi kapat',
      'editor.phase':
          'Medya içe aktarma, oynatma ve zaman çizelgesi düzenleme Phase 2–3 ile gelecek. Aşağıdaki proje ayarları tamamen çalışır ve diske kaydedilir.',
      'track.video': 'Video',
      'track.audio': 'Ses',
      'track.text': 'Metin',
      'track.subtitle': 'Altyazı',
      'track.overlay': 'Katman',
      'tools.title': 'Medya Araçları',
      'more.title': 'Daha Fazla',
      'more.ai': 'Yapay Zekâ Entegrasyonları',
      'more.publisher': 'Sosyal Yayıncı',
      'more.settings': 'Ayarlar',
      'phase.title': 'Henüz kullanılamıyor',
      'phase.msg':
          'Bu modül Phase {n} için planlandı. Gerçekten çalışana kadar çalışıyormuş gibi gösterilmiyor.',
      'settings.title': 'Ayarlar',
      'settings.language': 'Dil',
      'settings.storage': 'Depolama',
      'settings.projectsSize': 'Bu cihazdaki projeler',
      'settings.rescan': 'Proje dizinini yeniden oluştur',
      'settings.rescanDone': 'Dizin yenilendi: {n} proje',
      'settings.privacy': 'Gizlilik',
      'settings.privacyText':
          'VROQ STUDIO tamamen çevrimdışı çalışır. Projeler ve medya bu cihazda kalır. Hiçbir şey yüklenmez ve telemetri toplanmaz. Harici servisler (yapay zekâ, sosyal yayın) yalnızca sen yapılandırdıktan ve her aktarımı onayladıktan sonra kullanılacak.',
      'settings.about': 'Hakkında',
      'settings.version': 'Uygulama sürümü',
      'error.title': 'Bir şeyler ters gitti',
      'update.title': 'Uygulama güncellemeleri',
      'update.current': 'Yüklü sürüm',
      'update.auto': 'Açılışta otomatik denetle',
      'update.check': 'Güncellemeleri denetle',
      'update.checking': 'Denetleniyor…',
      'update.upToDate': 'En son sürümü kullanıyorsun.',
      'update.available': 'Yeni sürüm var: {name}',
      'update.install': 'İndir ve kur',
      'update.downloading': 'İndiriliyor… %{pct}',
      'update.verifying': 'Bütünlük doğrulanıyor (SHA-256)…',
      'update.installing': 'Android yükleyicisi açılıyor…',
      'update.needsPermission':
          'Android, VROQ STUDIO\'nun güncelleme kurabilmesi için izin istiyor. İzni ver, sonra geri dönüp Kur\'a dokun.',
      'update.openSettings': 'İzin ayarlarını aç',
      'update.retryInstall': 'Kur',
      'update.disabled':
          'Güncellemeler yalnızca yayın hattında (CI) üretilen sürümlerde kullanılabilir.',
      'update.err.no_release':
          'Yayınlanmış sürüm bulunamadı. Depo herkese açık olmalı ve en az bir sürüm yayınlanmış olmalı.',
      'update.err.checksum_mismatch':
          'İndirilen dosya bütünlük denetiminden geçemedi ve silindi. Hiçbir şey kurulmadı.',
      'update.err.core_unavailable':
          'Rust çekirdeği yüklenmediği için indirme doğrulanamıyor. Güncelleme engellendi.',
      'update.err.generic': 'Güncelleme başarısız: {e}',
      'update.banner': 'Güncelleme var',
      'update.privacy':
          'Güncelleme denetimi GitHub\'a (api.github.com) bağlanır. Proje verisi gönderilmez.',
    },
  };
}

class StringsScope extends InheritedWidget {
  const StringsScope({super.key, required this.strings, required super.child});
  final S strings;

  @override
  bool updateShouldNotify(StringsScope oldWidget) =>
      oldWidget.strings.language != strings.language;
}
