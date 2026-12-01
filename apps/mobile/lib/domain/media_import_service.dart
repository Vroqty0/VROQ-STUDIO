import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:project_format/project_format.dart';

import '../core/rust_core.dart';
import '../platform/media_bridge.dart';
import 'project_service.dart';
import 'timeline_ops.dart';

/// Live state of an import, for the progress panel.
class ImportProgress {
  const ImportProgress({
    required this.index,
    required this.count,
    required this.name,
    required this.bytes,
    required this.total,
    this.hashing = false,
  });

  /// 1-based position of the current file.
  final int index;
  final int count;
  final String name;
  final int bytes;

  /// -1 when the source did not report its size.
  final int total;
  final bool hashing;

  double? get fraction => total > 0 ? (bytes / total).clamp(0.0, 1.0).toDouble() : null;
}

class ImportReport {
  ImportReport();

  final List<AssetRef> added = [];

  /// Original names of files already in the project (same SHA-256).
  final List<String> duplicates = [];

  /// Original name → error code (`no_space`, `unsupported`, …).
  final Map<String, String> failed = {};

  bool get isEmpty => added.isEmpty && duplicates.isEmpty && failed.isEmpty;
}

/// Copies picked media into the open project ("Full Project Package"),
/// probes it, hashes it with the Rust core and saves the manifest.
///
/// Consistency: files are copied first, then the manifest is saved. If the
/// save fails, every file copied in this run is deleted again, so no
/// unreferenced media is left behind.
class MediaImportService extends ChangeNotifier {
  MediaImportService({
    required this.bridge,
    required this.projects,
    required this.core,
  });

  final MediaBridge bridge;
  final ProjectService projects;
  final RustCore core;

  ImportProgress? _progress;
  ImportProgress? get progress => _progress;
  bool get running => _progress != null;

  void _set(ImportProgress? p) {
    _progress = p;
    notifyListeners();
  }

  /// Lets the user pick files, imports them into [draft]'s project and saves
  /// [draft] with the new assets. Returns null when the picker was
  /// cancelled, otherwise the report and the saved manifest.
  Future<(ImportReport, ProjectManifest)?> pickAndImport(
    ProjectManifest draft,
  ) async {
    if (running) return null;
    final picked = await bridge.pick();
    if (picked.isEmpty) return null;

    final store = projects.store;
    final report = ImportReport();
    final knownHashes = {
      for (final a in draft.assets)
        if (a.sha256 != null) a.sha256!,
    };
    try {
      await store.ensureMediaDirs(draft.id);
      for (var i = 0; i < picked.length; i++) {
        final item = picked[i];
        void show(int bytes, int total, {bool hashing = false}) => _set(
              ImportProgress(
                index: i + 1,
                count: picked.length,
                name: item.name,
                bytes: bytes,
                total: total,
                hashing: hashing,
              ),
            );
        show(0, item.sizeBytes ?? -1);

        final assetId = generateId();
        final rel = ProjectStore.assetRelativePath(
            assetId, extensionFor(item.name, item.mimeType));
        final dest = store.fileIn(draft.id, rel);
        final thumb = store.thumbnailFile(draft.id, assetId);
        final provisional =
            AssetRef(id: assetId, kind: AssetKind.video, relativePath: rel);

        try {
          final probed = await bridge.importFile(
            uri: item.uri,
            destPath: dest.path,
            thumbPath: thumb.path,
            onProgress: show,
          );
          show(probed.sizeBytes, probed.sizeBytes, hashing: true);
          final sha = core.isAvailable ? await _hash(dest.path) : null;
          if (sha != null && knownHashes.contains(sha)) {
            await store.deleteAssetFiles(draft.id, provisional);
            report.duplicates.add(item.name);
            continue;
          }
          if (sha != null) knownHashes.add(sha);
          report.added.add(AssetRef(
            id: assetId,
            kind: probed.kind,
            relativePath: rel,
            sha256: sha,
            sizeBytes: probed.sizeBytes,
            name: item.name,
            media: probed.info,
          ));
        } on PlatformException catch (e) {
          await store.deleteAssetFiles(draft.id, provisional);
          report.failed[item.name] = e.code;
          if (e.code == 'no_space') break; // later files would fail too
        } catch (_) {
          await store.deleteAssetFiles(draft.id, provisional);
          report.failed[item.name] = 'io';
        }
      }

      if (report.added.isEmpty) return (report, draft);
      try {
        final saved = await projects.saveCurrent(
            draft.copyWith(assets: [...draft.assets, ...report.added]));
        return (report, saved);
      } catch (_) {
        for (final a in report.added) {
          await store.deleteAssetFiles(draft.id, a);
        }
        rethrow;
      }
    } finally {
      _set(null);
    }
  }

  /// SHA-256 in a background isolate (media can be gigabytes). Skipped when
  /// the Rust core is unavailable: the asset is still usable, only duplicate
  /// detection and relinking lose their hash. Static so the isolate closure
  /// captures nothing but the path.
  static Future<String> _hash(String path) =>
      Isolate.run(() => RustCore.load().sha256File(path));

  /// Removes [assetId] (and its clips) from [draft], saves, then deletes the
  /// files. Files are only deleted after the manifest no longer refers to
  /// them.
  Future<ProjectManifest> removeAsset(
    ProjectManifest draft,
    String assetId,
  ) async {
    final asset = draft.assets.firstWhere((a) => a.id == assetId);
    final saved = await projects.saveCurrent(
        withoutAsset(draft, assetId));
    await projects.store.deleteAssetFiles(draft.id, asset);
    return saved;
  }
}
