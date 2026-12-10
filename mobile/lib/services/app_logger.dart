import 'package:flutter/foundation.dart';
import 'local_db.dart';

class AppLogEntry {
  final String level;
  final String tag;
  final String message;
  final DateTime timestamp;

  const AppLogEntry({
    required this.level,
    required this.tag,
    required this.message,
    required this.timestamp,
  });
}

/// Crash-proof global logger that stores logs in SQLite and notifies listeners.
class AppLogger {
  AppLogger._();
  static final AppLogger instance = AppLogger._();

  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  void info(String tag, String message) => _log('INFO', tag, message);
  void warn(String tag, String message) => _log('WARN', tag, message);
  void error(String tag, String message, [Object? err]) {
    final full = err != null ? '$message | $err' : message;
    _log('ERROR', tag, full);
  }

  static String redact(String raw) {
    return raw
        .replaceAll(
          RegExp(r'(cookie|set-cookie|authorization)\s*[:=]\s*[^\n\r;]+',
              caseSensitive: false),
          r'$1: [REDACTED]',
        )
        .replaceAll(
          RegExp(r'Bearer\s+[A-Za-z0-9\-._~+/]+=*', caseSensitive: false),
          'Bearer [REDACTED]',
        );
  }

  void _log(String level, String tag, String message) {
    final safeMessage = redact(message);
    debugPrint('[$level][$tag] $safeMessage');
    LocalDb.instance.insertLog(level, tag, safeMessage).then((_) {
      revision.value++;
    }).catchError((_) {
      // Never throw from logger
    });
  }
}
