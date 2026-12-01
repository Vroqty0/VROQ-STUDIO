import 'package:sqflite/sqflite.dart';

/// Outcome of one export or media-tool run.
enum ExportStatus { done, failed, cancelled }

/// One row of `export_history`.
class ExportRecord {
  const ExportRecord({
    required this.id,
    required this.projectId,
    required this.fileName,
    required this.preset,
    required this.status,
    required this.createdAt,
  });

  final int id;

  /// Null for media-tool runs (they are not tied to a project).
  final String? projectId;

  /// File name only: the file itself lives in the cache until the user
  /// saves or shares it, so a full path would soon point nowhere.
  final String fileName;

  /// What was produced, e.g. `mp4 1080x1920`, `m4a`, `tool:gif`.
  final String preset;
  final ExportStatus status;
  final DateTime createdAt;
}

/// Small log of exports and tool runs (newest first), capped at [maxRows].
class ExportHistoryRepository {
  ExportHistoryRepository(this._db);

  final Database _db;
  static const int maxRows = 200;

  Future<void> record({
    String? projectId,
    required String fileName,
    required String preset,
    required ExportStatus status,
    DateTime? at,
  }) async {
    final now = (at ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    await _db.transaction((txn) async {
      await txn.insert('export_history', {
        'project_id': projectId,
        'output_path': fileName,
        'preset': preset,
        'status': status.name,
        'created_at': now,
      });
      // Keep the table small: drop everything past the newest maxRows.
      await txn.rawDelete('''
        DELETE FROM export_history WHERE id NOT IN (
          SELECT id FROM export_history ORDER BY created_at DESC, id DESC LIMIT ?
        )''', [maxRows]);
    });
  }

  Future<List<ExportRecord>> recent({int limit = 50}) async {
    final rows = await _db.query(
      'export_history',
      orderBy: 'created_at DESC, id DESC',
      limit: limit,
    );
    return [
      for (final r in rows)
        ExportRecord(
          id: r['id'] as int,
          projectId: r['project_id'] as String?,
          fileName: r['output_path'] as String,
          preset: r['preset'] as String,
          status: ExportStatus.values.firstWhere(
            (s) => s.name == r['status'],
            orElse: () => ExportStatus.failed,
          ),
          createdAt: DateTime.fromMillisecondsSinceEpoch(
              r['created_at'] as int,
              isUtc: true),
        ),
    ];
  }

  Future<void> clear() => _db.delete('export_history');
}
