import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'ids.dart';
import 'manifest.dart';
import 'migration.dart';
import 'validation.dart';

class ProjectCorruptException implements Exception {
  const ProjectCorruptException(this.projectId, this.cause);
  final String projectId;
  final Object cause;

  @override
  String toString() => 'Project $projectId is unreadable: $cause';
}

class ProjectLoadResult {
  const ProjectLoadResult(this.manifest, {this.recoveredFromBackup = false});
  final ProjectManifest manifest;

  /// True when manifest.json was damaged and the backup was restored.
  final bool recoveredFromBackup;
}

class ProjectScanEntry {
  const ProjectScanEntry(this.id, {this.result, this.error});
  final String id;
  final ProjectLoadResult? result;
  final Object? error;
}

/// File-system storage for projects. All writes are atomic
/// (temp file -> flush -> rename) and the previous good manifest is kept as
/// `manifest.json.bak` for crash recovery.
class ProjectStore {
  ProjectStore(this.root);

  final Directory root;

  static const String manifestName = 'manifest.json';
  static const String projectDirSuffix = '.vroqproj';
  static const String assetsDirName = 'assets';
  static const String cacheDirName = 'cache';

  Directory dirFor(String id) {
    if (!isValidId(id)) {
      throw ArgumentError.value(id, 'id', 'Invalid project id');
    }
    return Directory(p.join(root.path, '$id$projectDirSuffix'));
  }

  File _manifest(String id) => File(p.join(dirFor(id).path, manifestName));
  File _backup(String id) => File('${_manifest(id).path}.bak');
  File _temp(String id) => File('${_manifest(id).path}.tmp');

  static ProjectManifest _parse(String text) {
    final raw = asJsonMap(jsonDecode(text), 'manifest');
    return ProjectManifest.fromJson(migrateManifestJson(raw));
  }

  static String _encode(ProjectManifest m) =>
      const JsonEncoder.withIndent('  ').convert(m.toJson());

  Future<ProjectManifest> create({
    required String name,
    required TimelineSettings timeline,
    DateTime? now,
  }) async {
    final err = validateProjectName(name);
    if (err != null) throw ArgumentError.value(name, 'name', err.name);
    timeline.validate();

    await root.create(recursive: true);
    final id = generateId();
    final dir = dirFor(id);
    if (await dir.exists()) throw StateError('Project id collision');
    await dir.create();
    try {
      await Directory(p.join(dir.path, assetsDirName)).create();
      final m = ProjectManifest.create(
        id: id,
        name: name.trim(),
        timeline: timeline,
        now: now ?? DateTime.now(),
      );
      await _writeAtomic(m);
      return m;
    } catch (_) {
      await _deleteQuietly(dir);
      rethrow;
    }
  }

  /// Saves [m]. When [touch] is true, modifiedAt is set to now.
  Future<ProjectManifest> save(
    ProjectManifest m, {
    bool touch = true,
    DateTime? now,
  }) async {
    final dir = dirFor(m.id);
    if (!await dir.exists()) {
      throw FileSystemException('Project folder is missing', dir.path);
    }
    final out =
        touch ? m.copyWith(modifiedAt: (now ?? DateTime.now()).toUtc()) : m;
    await _writeAtomic(out);
    return out;
  }

  Future<void> _writeAtomic(ProjectManifest m) async {
    final err = validateProjectName(m.name);
    if (err != null) throw ArgumentError.value(m.name, 'name', err.name);
    m.timeline.validate();

    final target = _manifest(m.id);
    final tmp = _temp(m.id);
    final text = _encode(m);

    await tmp.writeAsString(text, flush: true);
    // Read back to make sure what hit the disk is a valid manifest.
    _parse(await tmp.readAsString());

    // Keep the previous manifest as backup, but only if it is itself valid,
    // so a damaged file never overwrites a good backup.
    if (await target.exists()) {
      try {
        _parse(await target.readAsString());
        await target.copy(_backup(m.id).path);
      } catch (_) {
        // current manifest is damaged; leave the existing backup alone
      }
    }
    await tmp.rename(target.path);
  }

  Future<ProjectLoadResult> load(String id) async {
    final dir = dirFor(id);
    if (!await dir.exists()) {
      throw FileSystemException('Project folder is missing', dir.path);
    }
    await _deleteQuietly(_temp(id)); // leftover from an interrupted save

    Object? primaryError;
    try {
      final m = _parse(await _manifest(id).readAsString());
      if (m.id != id) throw const FormatException('Manifest id mismatch');
      return ProjectLoadResult(m);
    } on UnsupportedFormatVersion {
      rethrow;
    } catch (e) {
      primaryError = e;
    }

    try {
      final m = _parse(await _backup(id).readAsString());
      if (m.id != id) throw const FormatException('Backup id mismatch');
      // Restore the backup as the main manifest without touching dates.
      final tmp = _temp(id);
      await tmp.writeAsString(_encode(m), flush: true);
      await tmp.rename(_manifest(id).path);
      return ProjectLoadResult(m, recoveredFromBackup: true);
    } catch (_) {
      throw ProjectCorruptException(id, primaryError);
    }
  }

  /// Lists every project folder under [root]; unreadable ones are reported
  /// with their error instead of being silently skipped.
  Future<List<ProjectScanEntry>> scan() async {
    if (!await root.exists()) return const [];
    final out = <ProjectScanEntry>[];
    await for (final e in root.list(followLinks: false)) {
      if (e is! Directory) continue;
      final base = p.basename(e.path);
      if (!base.endsWith(projectDirSuffix)) continue;
      final id = base.substring(0, base.length - projectDirSuffix.length);
      if (!isValidId(id)) continue;
      try {
        out.add(ProjectScanEntry(id, result: await load(id)));
      } catch (err) {
        out.add(ProjectScanEntry(id, error: err));
      }
    }
    return out;
  }

  /// Copies a project (including its assets folder, excluding caches) under a
  /// new id and name.
  Future<ProjectManifest> duplicate(
    String id, {
    required String newName,
    DateTime? now,
  }) async {
    final err = validateProjectName(newName);
    if (err != null) throw ArgumentError.value(newName, 'name', err.name);
    final src = (await load(id)).manifest;
    final newId = generateId();
    final dst = dirFor(newId);
    await dst.create();
    try {
      await _copyDir(
        dirFor(id),
        dst,
        skip: {
          manifestName,
          '$manifestName.bak',
          '$manifestName.tmp',
          cacheDirName,
        },
      );
      final t = (now ?? DateTime.now()).toUtc();
      final m = src.copyWith(
        id: newId,
        name: newName.trim(),
        createdAt: t,
        modifiedAt: t,
      );
      await _writeAtomic(m);
      return m;
    } catch (_) {
      await _deleteQuietly(dst);
      rethrow;
    }
  }

  /// Deletes the project folder only. Media referenced from outside the
  /// project folder is never touched.
  Future<void> delete(String id) async {
    final dir = dirFor(id);
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  Future<int> sizeOf(String id) => _dirSize(dirFor(id));

  Future<int> totalSize() async {
    if (!await root.exists()) return 0;
    return _dirSize(root);
  }

  static Future<int> _dirSize(Directory d) async {
    var total = 0;
    await for (final e in d.list(recursive: true, followLinks: false)) {
      if (e is File) total += await e.length();
    }
    return total;
  }

  static Future<void> _copyDir(
    Directory from,
    Directory to, {
    Set<String> skip = const {},
  }) async {
    await for (final e in from.list(followLinks: false)) {
      final name = p.basename(e.path);
      if (skip.contains(name)) continue;
      final target = p.join(to.path, name);
      if (e is Directory) {
        await Directory(target).create();
        await _copyDir(e, Directory(target));
      } else if (e is File) {
        await e.copy(target);
      }
    }
  }

  static Future<void> _deleteQuietly(FileSystemEntity e) async {
    try {
      if (await e.exists()) await e.delete(recursive: true);
    } catch (_) {}
  }
}
