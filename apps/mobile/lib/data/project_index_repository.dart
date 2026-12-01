import 'package:project_format/project_format.dart';
import 'package:sqflite/sqflite.dart';

/// Row in the local project index (fast listing without parsing manifests).
class ProjectSummary {
  const ProjectSummary({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.modifiedAt,
    required this.width,
    required this.height,
    required this.fpsNum,
    required this.fpsDen,
    required this.aspect,
    this.lastOpenedAt,
  });

  factory ProjectSummary.fromManifest(ProjectManifest m,
          {DateTime? lastOpenedAt}) =>
      ProjectSummary(
        id: m.id,
        name: m.name,
        createdAt: m.createdAt,
        modifiedAt: m.modifiedAt,
        width: m.timeline.width,
        height: m.timeline.height,
        fpsNum: m.timeline.fpsNum,
        fpsDen: m.timeline.fpsDen,
        aspect: m.timeline.aspect.id,
        lastOpenedAt: lastOpenedAt,
      );

  factory ProjectSummary.fromRow(Map<String, Object?> r) {
    DateTime ms(Object? v) =>
        DateTime.fromMillisecondsSinceEpoch(v as int, isUtc: true);
    return ProjectSummary(
      id: r['id'] as String,
      name: r['name'] as String,
      createdAt: ms(r['created_at']),
      modifiedAt: ms(r['modified_at']),
      lastOpenedAt: r['last_opened_at'] == null ? null : ms(r['last_opened_at']),
      width: r['width'] as int,
      height: r['height'] as int,
      fpsNum: r['fps_num'] as int,
      fpsDen: r['fps_den'] as int,
      aspect: r['aspect'] as String,
    );
  }

  final String id;
  final String name;
  final DateTime createdAt;
  final DateTime modifiedAt;
  final DateTime? lastOpenedAt;
  final int width;
  final int height;
  final int fpsNum;
  final int fpsDen;
  final String aspect;

  String get fpsLabel => fpsDen == 1
      ? '$fpsNum fps'
      : '${(fpsNum / fpsDen).toStringAsFixed(2)} fps';

  Map<String, Object?> toRow() => {
        'id': id,
        'name': name,
        'created_at': createdAt.millisecondsSinceEpoch,
        'modified_at': modifiedAt.millisecondsSinceEpoch,
        'last_opened_at': lastOpenedAt?.millisecondsSinceEpoch,
        'width': width,
        'height': height,
        'fps_num': fpsNum,
        'fps_den': fpsDen,
        'aspect': aspect,
      };
}

/// Repository over the `projects` table. Accepts any [DatabaseExecutor] so
/// callers can run it inside a transaction.
class ProjectIndexRepository {
  const ProjectIndexRepository(this.db);

  final Database db;

  Future<List<ProjectSummary>> all() async {
    final rows = await db.query('projects', orderBy: 'modified_at DESC');
    return rows.map(ProjectSummary.fromRow).toList();
  }

  Future<List<ProjectSummary>> recent({int limit = 5}) async {
    final rows = await db.query(
      'projects',
      orderBy: 'COALESCE(last_opened_at, modified_at) DESC',
      limit: limit,
    );
    return rows.map(ProjectSummary.fromRow).toList();
  }

  Future<void> upsert(ProjectSummary s, [DatabaseExecutor? exec]) async {
    final e = exec ?? db;
    // Preserve last_opened_at if the caller did not provide one.
    final row = s.toRow();
    if (s.lastOpenedAt == null) {
      final existing = await e.query('projects',
          columns: ['last_opened_at'], where: 'id = ?', whereArgs: [s.id]);
      if (existing.isNotEmpty) {
        row['last_opened_at'] = existing.first['last_opened_at'];
      }
    }
    await e.insert('projects', row,
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> markOpened(String id, DateTime at) async {
    await db.update(
      'projects',
      {'last_opened_at': at.toUtc().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> remove(String id, [DatabaseExecutor? exec]) async {
    await (exec ?? db).delete('projects', where: 'id = ?', whereArgs: [id]);
  }

  /// Makes the index match exactly the given set of projects (one transaction).
  Future<void> replaceAll(List<ProjectSummary> items) async {
    await db.transaction((txn) async {
      final keep = items.map((s) => s.id).toSet();
      final rows = await txn.query('projects', columns: ['id']);
      for (final r in rows) {
        final id = r['id'] as String;
        if (!keep.contains(id)) await remove(id, txn);
      }
      for (final s in items) {
        await upsert(s, txn);
      }
    });
  }
}
