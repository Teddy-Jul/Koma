import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';

import 'app_logger.dart';
import 'local_db.dart';

class BackupCrypto {
  BackupCrypto._();

  static const String encryptedFormat = 'koma-encrypted-v1';
  static const int pbkdf2Iterations = 100000;
  static const int _saltLength = 16;
  static const int _nonceLength = 12;
  static const int _macLength = 16;

  static final AesGcm _aesGcm = AesGcm.with256bits();
  static final Pbkdf2 _pbkdf2 = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: pbkdf2Iterations,
    bits: 256,
  );

  static bool isEncryptedEnvelope(Map<String, dynamic> decoded) {
    return decoded['format'] == encryptedFormat;
  }

  static Future<SecretKey> _deriveKey(
    String password,
    List<int> salt,
    int iterations,
  ) {
    final kdf = iterations == pbkdf2Iterations
        ? _pbkdf2
        : Pbkdf2(
            macAlgorithm: Hmac.sha256(),
            iterations: iterations,
            bits: 256,
          );
    return kdf.deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: salt,
    );
  }

  static List<int> _randomBytes(int length) {
    final rng = Random.secure();
    return List<int>.generate(length, (_) => rng.nextInt(256));
  }

  static Future<String> encryptPayload(
    Map<String, dynamic> payload,
    String password,
  ) async {
    if (password.isEmpty) {
      throw ArgumentError('Backup password cannot be empty');
    }
    final plainBytes = utf8.encode(jsonEncode(payload));
    final salt = _randomBytes(_saltLength);
    final iv = _randomBytes(_nonceLength);
    final key = await _deriveKey(password, salt, pbkdf2Iterations);
    final secretBox = await _aesGcm.encrypt(
      plainBytes,
      secretKey: key,
      nonce: iv,
    );
    final combined = <int>[...secretBox.cipherText, ...secretBox.mac.bytes];
    final envelope = <String, dynamic>{
      'format': encryptedFormat,
      'kdf': 'PBKDF2WithHmacSHA256',
      'iterations': pbkdf2Iterations,
      'cipher': 'AES-256-GCM',
      'salt': base64Encode(salt),
      'iv': base64Encode(iv),
      'data': base64Encode(combined),
    };
    return jsonEncode(envelope);
  }

  static Future<Map<String, dynamic>> decryptEnvelope(
    Map<String, dynamic> envelope,
    String password,
  ) async {
    if (password.isEmpty) {
      throw const FormatException('Backup password is required');
    }
    if (!isEncryptedEnvelope(envelope)) {
      throw const FormatException('Unsupported encrypted backup format');
    }
    final iterations = (envelope['iterations'] as num?)?.toInt() ?? pbkdf2Iterations;
    if (iterations < 1000 || iterations > 1000000) {
      throw const FormatException('Invalid backup key derivation parameters');
    }

    final saltB64 = envelope['salt']?.toString() ?? '';
    final ivB64 = envelope['iv']?.toString() ?? '';
    final dataB64 = envelope['data']?.toString() ?? '';
    if (saltB64.isEmpty || ivB64.isEmpty || dataB64.isEmpty) {
      throw const FormatException('Corrupted encrypted backup envelope');
    }

    final List<int> salt;
    final List<int> iv;
    final List<int> combined;
    try {
      salt = base64Decode(saltB64);
      iv = base64Decode(ivB64);
      combined = base64Decode(dataB64);
    } catch (_) {
      throw const FormatException('Corrupted encrypted backup encoding');
    }

    if (iv.length != _nonceLength || combined.length <= _macLength) {
      throw const FormatException('Corrupted encrypted backup payload');
    }

    final cipherText = combined.sublist(0, combined.length - _macLength);
    final macBytes = combined.sublist(combined.length - _macLength);
    final key = await _deriveKey(password, salt, iterations);

    try {
      final clearBytes = await _aesGcm.decrypt(
        SecretBox(cipherText, nonce: iv, mac: Mac(macBytes)),
        secretKey: key,
      );
      final decoded = jsonDecode(utf8.decode(clearBytes));
      if (decoded is! Map) {
        throw const FormatException('Invalid decrypted backup payload');
      }
      return Map<String, dynamic>.from(decoded);
    } on SecretBoxAuthenticationError {
      throw const FormatException('Wrong password or corrupted backup file');
    }
  }
}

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
  static const String _keyBackupPassword = 'backup_encryption_password';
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

  Future<String> getBackupPassword() async {
    return LocalDb.instance.getSetting(_keyBackupPassword, '');
  }

  Future<bool> hasBackupPassword() async {
    final pwd = await getBackupPassword();
    return pwd.isNotEmpty;
  }

  Future<void> setBackupPassword(String password) async {
    await LocalDb.instance.setSetting(_keyBackupPassword, password);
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

  /// Writes an encrypted backup to the configured SAF folder and returns the filename.
  Future<String> backupNow({String? password}) async {
    if (!Platform.isAndroid) {
      throw UnsupportedError('Folder backup is only supported on Android');
    }
    final folder = await getFolderInfo();
    if (!folder.isConfigured) {
      throw StateError('No backup folder selected');
    }

    final effectivePassword = (password != null && password.isNotEmpty)
        ? password
        : await getBackupPassword();
    if (effectivePassword.isEmpty) {
      throw StateError('Backup password not set');
    }

    final payload = await LocalDb.instance.exportBackupData();
    final encryptedContent = await BackupCrypto.encryptPayload(
      payload,
      effectivePassword,
    );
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
      'content': encryptedContent,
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

  /// Prompts the user to select a backup file (encrypted or legacy JSON) and restores it.
  Future<Map<String, int>?> restoreFromPicker({
    Future<String?> Function()? onPasswordRequired,
  }) async {
    if (!Platform.isAndroid) return null;
    final raw = await _channel.invokeMethod<String>('pickBackupFile');
    if (raw == null || raw.trim().isEmpty) return null;

    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('Invalid backup file format');
    }
    var payload = Map<String, dynamic>.from(decoded);
    if (BackupCrypto.isEncryptedEnvelope(payload)) {
      final savedPassword = await getBackupPassword();
      Map<String, dynamic>? decrypted;
      if (savedPassword.isNotEmpty) {
        try {
          decrypted = await BackupCrypto.decryptEnvelope(payload, savedPassword);
        } on FormatException {
          decrypted = null;
        }
      }
      if (decrypted == null) {
        if (onPasswordRequired == null) {
          throw const FormatException('Backup password is required to decrypt');
        }
        final entered = await onPasswordRequired();
        if (entered == null || entered.isEmpty) return null;
        decrypted = await BackupCrypto.decryptEnvelope(payload, entered);
      }
      payload = decrypted;
    }
    final counts = await LocalDb.instance.importBackupData(payload);
    AppLogger.instance.info(
      'Backup',
      'Restored backup (${counts['bookmarks']} bookmarks, ${counts['history']} history)',
    );
    return counts;
  }
}
