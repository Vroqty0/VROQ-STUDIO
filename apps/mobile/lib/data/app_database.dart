import 'package:sqflite/sqflite.dart';

/// Local application metadata (NOT project content — the .vroq manifest on
/// disk is the source of truth; this database is an index + preferences).
///
/// Schema changes are applied through [_migrations]: entry i upgrades the
/// database from version i to i + 1. Never edit an existing migration.
class AppDatabase {
  AppDatabase._(this.db);

  final Database db;

  static const int schemaVersion = 1;

  static final List<Future<void> Function(Transaction)> _migrations = [
    // v0 -> v1
    (txn) async {
      await txn.execute('''
        CREATE TABLE projects (
          id              TEXT PRIMARY KEY,
          name            TEXT NOT NULL,
          created_at      INTEGER NOT NULL,
          modified_at     INTEGER NOT NULL,
          last_opened_at  INTEGER,
          width           INTEGER NOT NULL,
          height          INTEGER NOT NULL,
          fps_num         INTEGER NOT NULL,
          fps_den         INTEGER NOT NULL,
          aspect          TEXT NOT NULL
        )
      ''');
      await txn.execute(
          'CREATE INDEX idx_projects_modified ON projects(modified_at DESC)');
      await txn.execute('''
        CREATE TABLE preferences (
          key   TEXT PRIMARY KEY,
          value TEXT NOT NULL
        )
      ''');
      // Created now so later phases only add columns, never restructure.
      await txn.execute('''
        CREATE TABLE export_history (
          id           INTEGER PRIMARY KEY AUTOINCREMENT,
          project_id   TEXT,
          output_path  TEXT NOT NULL,
          preset       TEXT NOT NULL,
          status       TEXT NOT NULL,
          created_at   INTEGER NOT NULL
        )
      ''');
      await txn.execute('''
        CREATE TABLE cache_entries (
          key         TEXT PRIMARY KEY,
          kind        TEXT NOT NULL,
          path        TEXT NOT NULL,
          size_bytes  INTEGER NOT NULL,
          created_at  INTEGER NOT NULL
        )
      ''');
    },
  ];

  static Future<AppDatabase> open(String path) async {
    assert(_migrations.length == schemaVersion);
    final db = await openDatabase(
      path,
      version: schemaVersion,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) async {
        await db.transaction((txn) async {
          for (var i = 0; i < version; i++) {
            await _migrations[i](txn);
          }
        });
      },
      onUpgrade: (db, from, to) async {
        await db.transaction((txn) async {
          for (var i = from; i < to; i++) {
            await _migrations[i](txn);
          }
        });
      },
    );
    return AppDatabase._(db);
  }

  Future<String?> getPreference(String key) async {
    final rows = await db.query(
      'preferences',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['value'] as String;
  }

  Future<void> setPreference(String key, String value) async {
    await db.insert(
      'preferences',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> close() => db.close();
}
