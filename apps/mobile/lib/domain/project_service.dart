import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:project_format/project_format.dart';

import '../core/rust_core.dart';
import '../data/project_index_repository.dart';

/// Outcome of opening a project, so the UI can tell the user about recovery.
class OpenResult {
  const OpenResult({required this.recoveredFromBackup});
  final bool recoveredFromBackup;
}

/// Project business logic. The UI never touches the file system or SQLite
/// directly; it calls this service and listens for changes.
///
/// Consistency rule: the manifest on disk is written first, then the index.
/// If the index ever drifts (crash between the two), [rescan] rebuilds it
/// from disk, and it runs on every app start.
class ProjectService extends ChangeNotifier {
  ProjectService({
    required this.store,
    required this.index,
    required this.core,
  });

  final ProjectStore store;
  final ProjectIndexRepository index;
  final RustCore core;

  List<ProjectSummary> _projects = const [];
  List<String> _unreadable = const [];
  ProjectManifest? _current;
  bool _busy = false;

  List<ProjectSummary> get projects => _projects;

  /// Project folders that exist on disk but could not be read.
  List<String> get unreadable => _unreadable;
  ProjectManifest? get current => _current;
  bool get busy => _busy;

  Future<T> _run<T>(Future<T> Function() body) async {
    _busy = true;
    notifyListeners();
    try {
      return await body();
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> _reloadList() async {
    _projects = await index.all();
  }

  /// Rebuilds the SQLite index from the project folders on disk.
  Future<int> rescan() => _run(() async {
        final entries = await store.scan();
        final ok = <ProjectSummary>[];
        final bad = <String>[];
        for (final e in entries) {
          final r = e.result;
          if (r != null) {
            ok.add(ProjectSummary.fromManifest(r.manifest));
          } else {
            bad.add(e.id);
          }
        }
        await index.replaceAll(ok);
        _unreadable = bad;
        await _reloadList();
        return ok.length;
      });

  Future<List<ProjectSummary>> recent({int limit = 5}) =>
      index.recent(limit: limit);

  Future<ProjectManifest> create({
    required String name,
    required TimelineSettings timeline,
  }) =>
      _run(() async {
        final m = await store.create(name: name, timeline: timeline);
        try {
          await index.upsert(ProjectSummary.fromManifest(m));
        } catch (_) {
          // Keep disk and index consistent: undo the folder if indexing fails.
          await store.delete(m.id);
          rethrow;
        }
        await _reloadList();
        return m;
      });

  Future<OpenResult> open(String id) => _run(() async {
        final r = await store.load(id);
        try {
          await store.cleanupPartials(id); // leftovers of a killed import
        } catch (_) {}
        _current = r.manifest;
        await index.upsert(ProjectSummary.fromManifest(r.manifest));
        await index.markOpened(id, DateTime.now());
        await _reloadList();
        return OpenResult(recoveredFromBackup: r.recoveredFromBackup);
      });

  void close() {
    _current = null;
    notifyListeners();
  }

  /// Persists changes to the open project (atomic save + index update).
  Future<ProjectManifest> saveCurrent(ProjectManifest updated) =>
      _run(() async {
        final saved = await store.save(updated);
        if (_current?.id == saved.id) _current = saved;
        await index.upsert(ProjectSummary.fromManifest(saved));
        await _reloadList();
        return saved;
      });

  Future<void> rename(String id, String newName) => _run(() async {
        final m = (await store.load(id)).manifest;
        final saved = await store.save(m.copyWith(name: newName.trim()));
        if (_current?.id == id) _current = saved;
        await index.upsert(ProjectSummary.fromManifest(saved));
        await _reloadList();
      });

  Future<ProjectManifest> duplicate(String id, String newName) =>
      _run(() async {
        final m = await store.duplicate(id, newName: newName);
        await index.upsert(ProjectSummary.fromManifest(m));
        await _reloadList();
        return m;
      });

  /// Deletes the project folder (only inside the app's project root) and its
  /// index row. Callers must confirm with the user first.
  Future<void> delete(String id) => _run(() async {
        await store.delete(id);
        await index.remove(id);
        if (_current?.id == id) _current = null;
        await _reloadList();
      });

  Future<int> storageUsedBytes() => store.totalSize();

  /// SHA-256 of the open project's manifest, computed by the Rust core.
  /// Returns null when the core is not available (never faked).
  String? manifestHash(String id) {
    if (!core.isAvailable) return null;
    final path = p.join(store.dirFor(id).path, ProjectStore.manifestName);
    return core.sha256File(path);
  }
}
