import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'app_logger.dart';
import 'local_db.dart';

class BackupFolderInfo {
  final String? uri;
  final String? name;

  const BackupFolderInfo({this.uri, this.name});

  bool get isConfigured => uri != null && uri!.isNotEmpty;
}

class BackupService {
  BackupService._();
  static final BackupService instance = BackupService._();

  static const MethodChannel _channel = MethodChannel('koma/backup');
  static const String _keyFolderUri = 'backup_folder_uri';
  static const String _keyFolderName = 'backup_folder_name';
  static const String _keyIntervalHours = 'auto_backup_interval_hours';
  static const String _keyLastBackupAt = 'last_backup_at';
  static const int _maxKeepFiles = 5;

  static const List<int> intervalOptionsHours = [0, 6, 12, 24, 168];

  bool _isRunning = false;

  Future<BackupFolderInfo> getFolderInfo() async {
    final uri = await LocalDb.instance.getSetting(_keyFolderUri, '');
    final name = await LocalDb.instance.getSetting(_keyFolderName, '');
    return BackupFolderInfo(uri: uri, name: name);
  }

  Future<int> getIntervalHours() async {
    final raw = await LocalDb.instance.getSetting(_keyIntervalHours, '0');
    return int.tryParse(raw) ?? 0;
  }

  Future<void> setIntervalHours(int hours) async {
    await LocalDb.instance.setSetting(_keyIntervalHours, hours.toString());
  }

  Future<DateTime?> getLastBackupAt() async {
    final raw = await LocalDb.instance.getSetting(_keyLastBackupAt, '');
    final ms = int.tryParse(raw);
    if (ms == null || ms <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<BackupFolderInfo?> pickFolder() async {
    if (!Platform.isAndroid) return null;
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>('pickFolder');
      if (result == null) return null;
      final uri = result['uri']?.toString();
      final name = result['name']?.toString();
      if (uri == null || uri.isEmpty) return null;
      await LocalDb.instance.setSetting(_keyFolderUri, uri);
      await LocalDb.instance.setSetting(_keyFolderName, name ?? uri);
      return BackupFolderInfo(uri: uri, name: name ?? uri);
    } catch (e) {
      AppLogger.instance.error('Backup', 'Failed to pick folder: $e');
      rethrow;
    }
  }

  /// Writes a JSON backup to the configured SAF folder and returns the filename.
  Future<String> backupNow() async {
    if (!Platform.isAndroid) {
      throw UnsupportedError('Folder backup is only supported on Android');
    }
    final folder = await getFolderInfo();
    if (!folder.isConfigured) {
      throw StateError('No backup folder selected');
    }

    final payload = await LocalDb.instance.exportBackupData();
    final jsonText = const JsonEncoder.withIndent('  ').convert(payload);
    final now = DateTime.now();
    final stamp =
        '${now.year.toString().padLeft(4, '0')}'
        '-${now.month.toString().padLeft(2, '0')}'
        '-${now.day.toString().padLeft(2, '0')}'
        '_${now.hour.toString().padLeft(2, '0')}'
        '${now.minute.toString().padLeft(2, '0')}';
    final fileName = 'koma_backup_$stamp.json';

    final savedName = await _channel.invokeMethod<String>('writeBackup', {
      'treeUri': folder.uri,
      'fileName': fileName,
      'content': jsonText,
      'maxKeep': _maxKeepFiles,
    });

    await LocalDb.instance.setSetting(
      _keyLastBackupAt,
      now.millisecondsSinceEpoch.toString(),
    );
    AppLogger.instance.info('Backup', 'Saved library backup: $savedName');
    return savedName ?? fileName;
  }

  /// Checks if an automatic backup is due and runs it silently in the background.
  Future<bool> checkAndRunAutoBackup() async {
    if (!Platform.isAndroid || _isRunning) return false;
    _isRunning = true;
    try {
      final intervalHours = await getIntervalHours();
      if (intervalHours <= 0) return false;

      final folder = await getFolderInfo();
      if (!folder.isConfigured) return false;

      final lastBackup = await getLastBackupAt();
      if (lastBackup != null) {
        final elapsed = DateTime.now().difference(lastBackup);
        if (elapsed.inHours < intervalHours) return false;
      }

      await backupNow();
      return true;
    } catch (e) {
      AppLogger.instance.warn('Backup', 'Auto-backup failed: $e');
      return false;
    } finally {
      _isRunning = false;
    }
  }

  /// Prompts the user to select a backup JSON file and restores it into SQLite.
  Future<Map<String, int>?> restoreFromPicker() async {
    if (!Platform.isAndroid) return null;
    final raw = await _channel.invokeMethod<String>('pickBackupFile');
    if (raw == null || raw.trim().isEmpty) return null;

    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('Invalid backup file format');
    }
    final counts = await LocalDb.instance.importBackupData(
      Map<String, dynamic>.from(decoded),
    );
    AppLogger.instance.info(
      'Backup',
      'Restored backup (${counts['bookmarks']} bookmarks, ${counts['history']} history)',
    );
    return counts;
  }
}
