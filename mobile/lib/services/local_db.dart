import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/manga.dart';

class LocalDb {
  LocalDb._();
  static final LocalDb instance = LocalDb._();

  final ValueNotifier<int> libraryRevision = ValueNotifier<int>(0);
  Database? _db;
  bool _dbUnavailable = false;
  final Map<String, String> _fallbackSettings = {};
  final List<Map<String, dynamic>> _fallbackLogs = [];

  Future<Database?> get db async {
    if (_db != null) return _db!;
    if (_dbUnavailable) return null;
    try {
      final dbPath = await getDatabasesPath();
      _db = await openDatabase(
        p.join(dbPath, 'komik_reader.db'),
        version: 3,
        onCreate: (db, version) async => _ensureTables(db),
        onUpgrade: (db, oldVersion, newVersion) async => _ensureTables(db),
      );
      return _db!;
    } catch (_) {
      _dbUnavailable = true;
      return null;
    }
  }

  Future<void> _ensureTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS bookmarks (
        manga_id TEXT NOT NULL,
        source_id TEXT NOT NULL,
        source_name TEXT NOT NULL,
        title TEXT NOT NULL,
        cover_url TEXT,
        last_known_chapter TEXT,
        last_chapter_number REAL NOT NULL DEFAULT 0,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (source_id, manga_id)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS history (
        manga_id TEXT NOT NULL,
        source_id TEXT NOT NULL,
        source_name TEXT NOT NULL,
        title TEXT NOT NULL,
        cover_url TEXT,
        chapter_id TEXT NOT NULL,
        chapter_number TEXT NOT NULL,
        read_at INTEGER NOT NULL,
        PRIMARY KEY (source_id, manga_id)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        level TEXT NOT NULL,
        tag TEXT NOT NULL,
        message TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS custom_sources (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        base_url TEXT NOT NULL,
        langs TEXT NOT NULL,
        description TEXT NOT NULL,
        preset TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS read_chapters (
        source_id TEXT NOT NULL,
        manga_id TEXT NOT NULL,
        chapter_id TEXT NOT NULL,
        read_at INTEGER NOT NULL,
        PRIMARY KEY (source_id, manga_id, chapter_id)
      )
    ''');
  }

  // --- Bookmarks ---
  Future<List<BookmarkItem>> getBookmarks() async {
    final database = await db;
    if (database == null) return [];
    final rows = await database.query('bookmarks', orderBy: 'updated_at DESC');
    return rows.map(BookmarkItem.fromMap).toList();
  }

  Future<bool> isBookmarked(String sourceId, String mangaId) async {
    final database = await db;
    if (database == null) return false;
    final rows = await database.query(
      'bookmarks',
      where: 'source_id = ? AND manga_id = ?',
      whereArgs: [sourceId, mangaId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<void> upsertBookmark(BookmarkItem item) async {
    final database = await db;
    if (database == null) return;
    await database.insert(
      'bookmarks',
      item.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    libraryRevision.value++;
  }

  Future<void> removeBookmark(String sourceId, String mangaId) async {
    final database = await db;
    if (database == null) return;
    await database.delete(
      'bookmarks',
      where: 'source_id = ? AND manga_id = ?',
      whereArgs: [sourceId, mangaId],
    );
    libraryRevision.value++;
  }

  // --- Reading History ---
  Future<List<HistoryItem>> getHistory() async {
    final database = await db;
    if (database == null) return [];
    final rows = await database.query('history', orderBy: 'read_at DESC', limit: 100);
    return rows.map(HistoryItem.fromMap).toList();
  }

  Future<HistoryItem?> getHistoryForManga(String sourceId, String mangaId) async {
    final database = await db;
    if (database == null) return null;
    final rows = await database.query(
      'history',
      where: 'source_id = ? AND manga_id = ?',
      whereArgs: [sourceId, mangaId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return HistoryItem.fromMap(rows.first);
  }

  Future<void> saveHistory(HistoryItem item) async {
    final database = await db;
    if (database == null) return;
    await database.insert(
      'history',
      item.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await database.insert(
      'read_chapters',
      {
        'source_id': item.sourceId,
        'manga_id': item.mangaId,
        'chapter_id': item.chapterId,
        'read_at': item.readAt,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    libraryRevision.value++;
  }

  Future<Set<String>> getReadChapterIds(String sourceId, String mangaId) async {
    final database = await db;
    if (database == null) return {};
    final rows = await database.query(
      'read_chapters',
      columns: ['chapter_id'],
      where: 'source_id = ? AND manga_id = ?',
      whereArgs: [sourceId, mangaId],
    );
    return rows.map((r) => r['chapter_id'] as String).toSet();
  }

  Future<void> removeHistory(String sourceId, String mangaId) async {
    final database = await db;
    if (database == null) return;
    await database.delete(
      'history',
      where: 'source_id = ? AND manga_id = ?',
      whereArgs: [sourceId, mangaId],
    );
    libraryRevision.value++;
  }

  Future<void> clearHistory() async {
    final database = await db;
    if (database == null) return;
    await database.delete('history');
    libraryRevision.value++;
  }

  // --- Settings ---
  Future<String> getSetting(String key, String fallback) async {
    final database = await db;
    if (database == null) return _fallbackSettings[key] ?? fallback;
    final rows = await database.query(
      'settings',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return fallback;
    return rows.first['value'] as String? ?? fallback;
  }

  Future<void> setSetting(String key, String value) async {
    final database = await db;
    if (database == null) {
      _fallbackSettings[key] = value;
      return;
    }
    await database.insert(
      'settings',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // --- App Logs ---
  Future<void> insertLog(String level, String tag, String message) async {
    final database = await db;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (database == null) {
      _fallbackLogs.insert(0, {
        'level': level,
        'tag': tag,
        'message': message,
        'created_at': now,
      });
      return;
    }
    await database.insert('logs', {
      'level': level,
      'tag': tag,
      'message': message,
      'created_at': now,
    });
    // Keep at most 500 recent log entries
    await database.execute(
      'DELETE FROM logs WHERE id NOT IN (SELECT id FROM logs ORDER BY id DESC LIMIT 500)',
    );
  }

  Future<List<Map<String, dynamic>>> getLogs({String? level}) async {
    final database = await db;
    if (database == null) return _fallbackLogs;
    if (level != null && level != 'ALL') {
      return database.query(
        'logs',
        where: 'level = ?',
        whereArgs: [level],
        orderBy: 'id DESC',
        limit: 300,
      );
    }
    return database.query('logs', orderBy: 'id DESC', limit: 300);
  }

  Future<void> clearLogs() async {
    final database = await db;
    if (database == null) {
      _fallbackLogs.clear();
      return;
    }
    await database.delete('logs');
  }

  // --- Custom Sources ---
  Future<List<Map<String, dynamic>>> getCustomSources() async {
    final database = await db;
    if (database == null) return [];
    return database.query('custom_sources');
  }

  Future<void> saveCustomSource(Map<String, dynamic> map) async {
    final database = await db;
    if (database == null) return;
    await database.insert(
      'custom_sources',
      map,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteCustomSource(String id) async {
    final database = await db;
    if (database == null) return;
    await database.delete(
      'custom_sources',
      where: 'id = ?',
      whereArgs: [id],
    );
  }
}
