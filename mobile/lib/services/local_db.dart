import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../engine/security.dart';
import '../models/manga.dart';

class LocalDb {
  LocalDb._();
  static final LocalDb instance = LocalDb._();

  static const MethodChannel _securityChannel = MethodChannel('koma/security');
  final ValueNotifier<int> libraryRevision = ValueNotifier<int>(0);
  Database? _db;
  bool _dbUnavailable = false;
  final Map<String, String> _fallbackSettings = {};
  final List<Map<String, dynamic>> _fallbackLogs = [];
  final Map<String, MangaDetail> _fallbackDetailCache = {};

  Future<Database?> get db async {
    if (_db != null) return _db!;
    if (_dbUnavailable) return null;
    try {
      final dbKey =
          await _securityChannel.invokeMethod<String>('getOrCreateDbKey');
      if (dbKey == null || dbKey.isEmpty) {
        _dbUnavailable = true;
        return null;
      }
      final dbPath = await getDatabasesPath();
      final legacyPath = p.join(dbPath, 'komik_reader.db');
      final encPath = p.join(dbPath, 'komik_reader_enc.db');
      final hadEnc = await File(encPath).exists();

      _db = await openDatabase(
        encPath,
        password: dbKey,
        version: 5,
        onCreate: (db, version) async => _ensureTables(db),
        onUpgrade: (db, oldVersion, newVersion) async => _ensureTables(db),
      );

      if (!hadEnc && await File(legacyPath).exists()) {
        await _migrateLegacyDb(legacyPath, _db!);
      }
      return _db!;
    } catch (_) {
      _dbUnavailable = true;
      return null;
    }
  }

  Future<void> _migrateLegacyDb(String legacyPath, Database target) async {
    Database? legacy;
    try {
      legacy = await openDatabase(legacyPath, readOnly: true);
      const tables = [
        'bookmarks',
        'history',
        'settings',
        'custom_sources',
        'read_chapters',
        'manga_detail_cache',
        'logs',
      ];
      await target.transaction((txn) async {
        for (final table in tables) {
          try {
            final rows = await legacy!.query(table);
            for (final row in rows) {
              await txn.insert(
                table,
                row,
                conflictAlgorithm: ConflictAlgorithm.ignore,
              );
            }
          } catch (_) {}
        }
      });
    } catch (_) {
      return;
    } finally {
      await legacy?.close();
    }
    for (final suffix in const ['', '-wal', '-shm', '-journal']) {
      try {
        final f = File('$legacyPath$suffix');
        if (await f.exists()) await f.delete();
      } catch (_) {}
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
        preset TEXT NOT NULL,
        selectors_json TEXT,
        version TEXT,
        icon_url TEXT
      )
    ''');
    for (final col in const [
      'ALTER TABLE custom_sources ADD COLUMN selectors_json TEXT',
      'ALTER TABLE custom_sources ADD COLUMN version TEXT',
      'ALTER TABLE custom_sources ADD COLUMN icon_url TEXT',
    ]) {
      try {
        await db.execute(col);
      } catch (_) {}
    }

    await db.execute('''
      CREATE TABLE IF NOT EXISTS read_chapters (
        source_id TEXT NOT NULL,
        manga_id TEXT NOT NULL,
        chapter_id TEXT NOT NULL,
        read_at INTEGER NOT NULL,
        PRIMARY KEY (source_id, manga_id, chapter_id)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS manga_detail_cache (
        source_id TEXT NOT NULL,
        manga_id TEXT NOT NULL,
        langs TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (source_id, manga_id, langs)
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
    if (await isSourceIncognito(item.sourceId)) return;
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
    if (await isSourceIncognito(item.sourceId)) return;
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

  static String formatReadAt(int millis) {
    if (millis <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(millis).toLocal();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '${dt.day} ${months[dt.month - 1]} ${dt.year}, $hh:$mm';
  }

  Future<Map<String, int>> getReadChapterTimestamps(
    String sourceId,
    String mangaId,
  ) async {
    final database = await db;
    if (database == null) return {};
    final rows = await database.query(
      'read_chapters',
      columns: ['chapter_id', 'read_at'],
      where: 'source_id = ? AND manga_id = ?',
      whereArgs: [sourceId, mangaId],
    );
    return {
      for (final r in rows)
        r['chapter_id'] as String: (r['read_at'] as int?) ?? 0,
    };
  }

  Future<Set<String>> getReadChapterIds(String sourceId, String mangaId) async {
    final map = await getReadChapterTimestamps(sourceId, mangaId);
    return map.keys.toSet();
  }

  Future<void> saveCachedMangaDetail(
    MangaDetail detail,
    List<String> langs,
  ) async {
    final langKey = langs.join(',');
    _fallbackDetailCache['${detail.sourceId}:${detail.id}:$langKey'] = detail;
    final database = await db;
    if (database == null) return;
    await database.insert(
      'manga_detail_cache',
      {
        'source_id': detail.sourceId,
        'manga_id': detail.id,
        'langs': langKey,
        'payload_json': jsonEncode(detail.toJson()),
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<MangaDetail?> getCachedMangaDetail(
    String sourceId,
    String mangaId,
    List<String> langs,
  ) async {
    final langKey = langs.join(',');
    final database = await db;
    if (database == null) {
      return _fallbackDetailCache['$sourceId:$mangaId:$langKey'];
    }
    final rows = await database.query(
      'manga_detail_cache',
      columns: ['payload_json'],
      where: 'source_id = ? AND manga_id = ? AND langs = ?',
      whereArgs: [sourceId, mangaId, langKey],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    try {
      final decoded = jsonDecode(rows.first['payload_json'] as String);
      if (decoded is Map<String, dynamic>) {
        return MangaDetail.fromJson(decoded);
      }
    } catch (_) {}
    return null;
  }

  Future<void> deleteCachedMangaDetail(
    String sourceId,
    String mangaId,
    List<String> langs,
  ) async {
    final langKey = langs.join(',');
    _fallbackDetailCache.remove('$sourceId:$mangaId:$langKey');
    final database = await db;
    if (database == null) return;
    await database.delete(
      'manga_detail_cache',
      where: 'source_id = ? AND manga_id = ? AND langs = ?',
      whereArgs: [sourceId, mangaId, langKey],
    );
  }

  Future<void> markChapterRead(
    String sourceId,
    String mangaId,
    String chapterId,
  ) async {
    if (await isSourceIncognito(sourceId)) return;
    final database = await db;
    if (database == null) return;
    await database.insert(
      'read_chapters',
      {
        'source_id': sourceId,
        'manga_id': mangaId,
        'chapter_id': chapterId,
        'read_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> markChaptersRead(
    String sourceId,
    String mangaId,
    List<String> chapterIds,
  ) async {
    if (chapterIds.isEmpty || await isSourceIncognito(sourceId)) return;
    final database = await db;
    if (database == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final batch = database.batch();
    for (final id in chapterIds) {
      batch.insert(
        'read_chapters',
        {
          'source_id': sourceId,
          'manga_id': mangaId,
          'chapter_id': id,
          'read_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> markChapterUnread(
    String sourceId,
    String mangaId,
    String chapterId,
  ) async {
    final database = await db;
    if (database == null) return;
    await database.delete(
      'read_chapters',
      where: 'source_id = ? AND manga_id = ? AND chapter_id = ?',
      whereArgs: [sourceId, mangaId, chapterId],
    );
  }

  Future<void> removeHistory(String sourceId, String mangaId) async {
    final database = await db;
    if (database == null) return;
    await database.delete(
      'history',
      where: 'source_id = ? AND manga_id = ?',
      whereArgs: [sourceId, mangaId],
    );
    await database.delete(
      'read_chapters',
      where: 'source_id = ? AND manga_id = ?',
      whereArgs: [sourceId, mangaId],
    );
    libraryRevision.value++;
  }

  Future<void> clearHistory() async {
    final database = await db;
    if (database == null) return;
    await database.delete('history');
    await database.delete('read_chapters');
    libraryRevision.value++;
  }

  // --- Settings ---
  Future<Set<String>> getIncognitoSources() async {
    final raw = await getSetting('incognito_sources', '');
    return raw
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toSet();
  }

  Future<bool> isSourceIncognito(String sourceId) async {
    final set = await getIncognitoSources();
    return set.contains(sourceId);
  }

  Future<void> setSourceIncognito(String sourceId, bool enabled) async {
    final set = await getIncognitoSources();
    if (enabled) {
      set.add(sourceId);
    } else {
      set.remove(sourceId);
    }
    await setSetting('incognito_sources', set.join(','));
  }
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

  // --- Custom Groups (Library & Sources) ---
  Future<List<String>> getGroups(String namespace) async {
    final raw = await getSetting('groups_$namespace', '[]');
    try {
      final list = (jsonDecode(raw) as List<dynamic>)
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
      return list;
    } catch (_) {
      return [];
    }
  }

  Future<void> addGroup(String namespace, String name) async {
    final clean = name.trim();
    if (clean.isEmpty) return;
    final groups = await getGroups(namespace);
    if (!groups.any((g) => g.toLowerCase() == clean.toLowerCase())) {
      groups.add(clean);
      await setSetting('groups_$namespace', jsonEncode(groups));
    }
  }

  Future<void> removeGroup(String namespace, String name) async {
    final groups = await getGroups(namespace);
    groups.removeWhere((g) => g == name);
    await setSetting('groups_$namespace', jsonEncode(groups));
    final map = await getGroupMap(namespace);
    map.removeWhere((_, v) => v == name);
    await setSetting('group_map_$namespace', jsonEncode(map));
  }

  Future<Map<String, String>> getGroupMap(String namespace) async {
    final raw = await getSetting('group_map_$namespace', '{}');
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map((k, v) => MapEntry(k, v.toString()));
    } catch (_) {
      return {};
    }
  }

  Future<void> setItemGroup(
    String namespace,
    String itemKey,
    String? groupName,
  ) async {
    final map = await getGroupMap(namespace);
    final clean = groupName?.trim() ?? '';
    if (clean.isEmpty) {
      map.remove(itemKey);
    } else {
      await addGroup(namespace, clean);
      map[itemKey] = clean;
    }
    await setSetting('group_map_$namespace', jsonEncode(map));
  }

  Future<Set<String>> getCollapsedGroups(String namespace) async {
    final raw = await getSetting('collapsed_groups_$namespace', '[]');
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => e.toString())
          .toSet();
    } catch (_) {
      return {};
    }
  }

  Future<void> setGroupCollapsed(
    String namespace,
    String groupName,
    bool collapsed,
  ) async {
    final set = await getCollapsedGroups(namespace);
    if (collapsed) {
      set.add(groupName);
    } else {
      set.remove(groupName);
    }
    await setSetting('collapsed_groups_$namespace', jsonEncode(set.toList()));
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

  // --- Backup & Restore ---
  static const Set<String> _localOnlySettingKeys = {
    'backup_folder_uri',
    'backup_folder_name',
    'last_backup_at',
    'backup_encryption_password',
  };

  /// Exports library, history, read chapters, custom sources, and settings.
  Future<Map<String, dynamic>> exportBackupData() async {
    final database = await db;
    if (database == null) {
      return {
        'version': 1,
        'exported_at': DateTime.now().toUtc().toIso8601String(),
        'bookmarks': <Map<String, dynamic>>[],
        'history': <Map<String, dynamic>>[],
        'read_chapters': <Map<String, dynamic>>[],
        'custom_sources': <Map<String, dynamic>>[],
        'settings': <Map<String, dynamic>>[],
      };
    }

    final bookmarks = await database.query('bookmarks');
    final history = await database.query('history');
    final readChapters = await database.query('read_chapters');
    final customSources = await database.query('custom_sources');
    final allSettings = await database.query('settings');
    final settings = allSettings
        .where((row) => !_localOnlySettingKeys.contains(row['key']))
        .toList();

    return {
      'version': 1,
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'bookmarks': bookmarks,
      'history': history,
      'read_chapters': readChapters,
      'custom_sources': customSources,
      'settings': settings,
    };
  }

  /// Restores library, history, read chapters, custom sources, and settings.
  Future<Map<String, int>> importBackupData(Map<String, dynamic> data) async {
    final database = await db;
    if (database == null) {
      return {'bookmarks': 0, 'history': 0, 'read_chapters': 0, 'custom_sources': 0};
    }

    const int maxRowsPerTable = 5000;
    List<Map<String, dynamic>> pickRows(
      String key,
      Set<String> allowedKeys, {
      required List<String> requiredStrings,
    }) {
      final raw = data[key];
      if (raw is! List) return const [];
      final out = <Map<String, dynamic>>[];
      for (final item in raw.take(maxRowsPerTable)) {
        if (item is! Map) continue;
        final clean = <String, dynamic>{};
        for (final k in allowedKeys) {
          if (item.containsKey(k)) clean[k] = item[k];
        }
        final hasRequired = requiredStrings.every(
          (req) => clean[req] is String && (clean[req] as String).isNotEmpty,
        );
        if (hasRequired) out.add(clean);
      }
      return out;
    }

    final bookmarks = pickRows(
      'bookmarks',
      {
        'manga_id',
        'source_id',
        'source_name',
        'title',
        'cover_url',
        'last_known_chapter',
        'last_chapter_number',
        'updated_at',
      },
      requiredStrings: ['manga_id', 'source_id', 'title'],
    );
    final history = pickRows(
      'history',
      {
        'manga_id',
        'source_id',
        'source_name',
        'title',
        'cover_url',
        'chapter_id',
        'chapter_number',
        'read_at',
      },
      requiredStrings: ['manga_id', 'source_id', 'title', 'chapter_id'],
    );
    final readChapters = pickRows(
      'read_chapters',
      {'manga_id', 'source_id', 'chapter_id', 'read_at'},
      requiredStrings: ['manga_id', 'source_id', 'chapter_id'],
    );
    final customSources = pickRows(
      'custom_sources',
      {
        'id',
        'name',
        'base_url',
        'langs',
        'description',
        'preset',
        'selectors_json',
        'version',
        'icon_url',
      },
      requiredStrings: ['id', 'name', 'base_url'],
    ).where((row) {
      try {
        SecurityGuard.validateExternalUrl(row['base_url'] as String);
        return true;
      } catch (_) {
        return false;
      }
    }).toList();
    final settings = pickRows(
      'settings',
      {'key', 'value'},
      requiredStrings: ['key'],
    ).where((row) => !_localOnlySettingKeys.contains(row['key'])).toList();

    await database.transaction((txn) async {
      for (final row in bookmarks) {
        await txn.insert('bookmarks', row, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      for (final row in history) {
        await txn.insert('history', row, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      for (final row in readChapters) {
        await txn.insert('read_chapters', row, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      for (final row in customSources) {
        await txn.insert('custom_sources', row, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      for (final row in settings) {
        await txn.insert('settings', row, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });

    libraryRevision.value++;
    return {
      'bookmarks': bookmarks.length,
      'history': history.length,
      'read_chapters': readChapters.length,
      'custom_sources': customSources.length,
    };
  }
}
