import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/build_info.dart';
import '../core/rust_core.dart';

/// A newer build published on GitHub Releases.
class AvailableUpdate {
  const AvailableUpdate({
    required this.buildNumber,
    required this.title,
    required this.notes,
    required this.apkUrl,
    required this.apkSize,
    required this.sha256Url,
  });

  final int buildNumber;
  final String title;
  final String notes;
  final Uri apkUrl;
  final int apkSize;
  final Uri sha256Url;
}

enum UpdatePhase {
  disabled,
  idle,
  checking,
  upToDate,
  available,
  downloading,
  verifying,
  needsPermission,
  installing,
  error,
}

/// In-app updates for sideloaded builds.
///
/// Flow: GitHub Releases API → download APK into cache/updates (streamed) →
/// verify SHA-256 (Rust core, background isolate) against the published
/// checksum → hand to the Android package installer. Android additionally
/// refuses the APK unless it is signed with the same key as this app.
class UpdateService extends ChangeNotifier {
  UpdateService({required this.core, HttpClient? client})
      : _client = client ?? HttpClient() {
    _client.connectionTimeout = const Duration(seconds: 15);
    _client.userAgent = 'VROQ-STUDIO/${BuildInfo.version}';
    if (!BuildInfo.updatesEnabled) _phase = UpdatePhase.disabled;
  }

  final RustCore core;
  final HttpClient _client;
  static const MethodChannel _installer = MethodChannel('vroq/installer');

  static const String apkAssetName = 'vroq-studio.apk';
  static const String shaAssetName = 'vroq-studio.apk.sha256';
  static const int maxApkBytes = 300 * 1024 * 1024;

  static final RegExp _tagPattern = RegExp(r'^build-(\d+)$');
  static const Set<String> _trustedHosts = {
    'github.com',
    'api.github.com',
  };

  UpdatePhase _phase = UpdatePhase.idle;
  AvailableUpdate? _update;
  double _progress = 0;
  String? _error;
  File? _downloaded;

  UpdatePhase get phase => _phase;
  AvailableUpdate? get update => _update;

  /// 0..1 while downloading.
  double get progress => _progress;
  String? get error => _error;

  bool get isBusy =>
      _phase == UpdatePhase.checking ||
      _phase == UpdatePhase.downloading ||
      _phase == UpdatePhase.verifying ||
      _phase == UpdatePhase.installing;

  void _set(UpdatePhase phase, {String? error}) {
    _phase = phase;
    _error = error;
    notifyListeners();
  }

  Future<void> check() async {
    if (!BuildInfo.updatesEnabled || isBusy) return;
    _set(UpdatePhase.checking);
    try {
      final uri = Uri.https(
          'api.github.com', '/repos/${BuildInfo.updateRepo}/releases/latest');
      final req = await _client.getUrl(uri);
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      final res = await req.close().timeout(const Duration(seconds: 20));
      if (res.statusCode == 404) {
        await res.drain<void>();
        // No release yet, or the repository is private (API needs a token,
        // and tokens are never embedded in the app).
        _set(UpdatePhase.error, error: 'no_release');
        return;
      }
      if (res.statusCode != 200) {
        await res.drain<void>();
        _set(UpdatePhase.error, error: 'HTTP ${res.statusCode}');
        return;
      }
      final body = await res.transform(utf8.decoder).join();
      final found = parseRelease(jsonDecode(body));
      if (found == null || found.buildNumber <= BuildInfo.buildNumber) {
        _update = null;
        _set(UpdatePhase.upToDate);
      } else {
        _update = found;
        _set(UpdatePhase.available);
      }
    } catch (e) {
      _set(UpdatePhase.error, error: e.toString());
    }
  }

  @visibleForTesting
  static AvailableUpdate? parseRelease(Object? json) {
    if (json is! Map) return null;
    final tag = json['tag_name'];
    if (tag is! String) return null;
    final m = _tagPattern.firstMatch(tag);
    if (m == null) return null;
    final assets = json['assets'];
    if (assets is! List) return null;

    Map? asset(String name) {
      for (final a in assets) {
        if (a is Map && a['name'] == name) return a;
      }
      return null;
    }

    final apk = asset(apkAssetName);
    final sha = asset(shaAssetName);
    if (apk == null || sha == null) return null;
    final apkUrl = Uri.tryParse('${apk['browser_download_url']}');
    final shaUrl = Uri.tryParse('${sha['browser_download_url']}');
    final size = apk['size'];
    if (apkUrl == null || shaUrl == null || size is! int) return null;
    if (!_trusted(apkUrl) || !_trusted(shaUrl)) return null;
    if (size <= 0 || size > maxApkBytes) return null;

    return AvailableUpdate(
      buildNumber: int.parse(m.group(1)!),
      title: (json['name'] as String?) ?? tag,
      notes: (json['body'] as String?) ?? '',
      apkUrl: apkUrl,
      apkSize: size,
      sha256Url: shaUrl,
    );
  }

  static bool _trusted(Uri u) =>
      u.scheme == 'https' && _trustedHosts.contains(u.host);

  /// Downloads, verifies and opens the system installer.
  Future<void> downloadAndInstall() async {
    final u = _update;
    if (u == null || isBusy) return;
    if (!core.isAvailable) {
      // Integrity cannot be verified without the core; never install blind.
      _set(UpdatePhase.error, error: 'core_unavailable');
      return;
    }
    try {
      final file = _downloaded ?? await _download(u);
      _downloaded = file;

      _set(UpdatePhase.verifying);
      final expected = (await _fetchText(u.sha256Url)).trim().split(RegExp(r'\s+')).first.toLowerCase();
      final path = file.path;
      final actual =
          await Isolate.run(() => RustCore.load().sha256File(path));
      if (expected.length != 64 || actual != expected) {
        _downloaded = null;
        await file.delete();
        _set(UpdatePhase.error, error: 'checksum_mismatch');
        return;
      }
      await _install(file);
    } catch (e) {
      _set(UpdatePhase.error, error: e.toString());
    }
  }

  /// Call after the user granted "install unknown apps".
  Future<void> retryInstall() async {
    final f = _downloaded;
    if (f == null || !await f.exists()) {
      _set(UpdatePhase.available);
      return;
    }
    await _install(f);
  }

  Future<void> openInstallSettings() =>
      _installer.invokeMethod<void>('openInstallSettings');

  Future<void> _install(File file) async {
    final allowed = await _installer.invokeMethod<bool>('canInstall') ?? false;
    if (!allowed) {
      _set(UpdatePhase.needsPermission);
      return;
    }
    _set(UpdatePhase.installing);
    await _installer.invokeMethod<void>('installApk', {'path': file.path});
    // The system installer takes over; if the user cancels, they can retry.
    _set(UpdatePhase.available);
  }

  Future<String> _fetchText(Uri uri) async {
    final req = await _client.getUrl(uri);
    final res = await req.close().timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      await res.drain<void>();
      throw HttpException('HTTP ${res.statusCode}', uri: uri);
    }
    final text = await res.transform(utf8.decoder).join();
    if (text.length > 1024) throw const FormatException('checksum too large');
    return text;
  }

  Future<File> _download(AvailableUpdate u) async {
    _progress = 0;
    _set(UpdatePhase.downloading);

    final cache = await getTemporaryDirectory();
    final dir = Directory(p.join(cache.path, 'updates'));
    if (await dir.exists()) await dir.delete(recursive: true); // old updates
    await dir.create(recursive: true);
    final part = File(p.join(dir.path, 'vroq-${u.buildNumber}.apk.part'));
    final done = File(p.join(dir.path, 'vroq-${u.buildNumber}.apk'));

    final req = await _client.getUrl(u.apkUrl);
    final res = await req.close();
    if (res.statusCode != 200) {
      await res.drain<void>();
      throw HttpException('HTTP ${res.statusCode}', uri: u.apkUrl);
    }
    final sink = part.openWrite();
    var received = 0;
    var lastNotify = 0;
    try {
      await for (final chunk in res) {
        received += chunk.length;
        if (received > u.apkSize) {
          throw const FormatException('download larger than announced');
        }
        sink.add(chunk);
        // Throttle UI updates to ~1% steps.
        final pct = received * 100 ~/ u.apkSize;
        if (pct != lastNotify) {
          lastNotify = pct;
          _progress = received / u.apkSize;
          notifyListeners();
        }
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    if (received != u.apkSize) {
      await part.delete();
      throw const FormatException('incomplete download');
    }
    return part.rename(done.path);
  }

  @override
  void dispose() {
    _client.close(force: true);
    super.dispose();
  }
}
