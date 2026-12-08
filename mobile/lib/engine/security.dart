import 'dart:typed_data';

class SecurityGuard {
  static const int maxImageBytes = 15 * 1024 * 1024;

  static Uri validateExternalUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      throw ArgumentError('Only http/https URLs are allowed');
    }
    final host = uri.host.toLowerCase();
    if (host.isEmpty ||
        host == 'localhost' ||
        host.endsWith('.local') ||
        host.endsWith('.internal')) {
      throw ArgumentError('Blocked local hostname');
    }
    if (_isPrivateIp(host)) {
      throw ArgumentError('Blocked private/loopback IP address');
    }
    return uri;
  }

  static bool _isPrivateIp(String host) {
    if (host == '::1') return true;
    final parts = host.split('.');
    if (parts.length != 4) return false;
    final octets = parts.map(int.tryParse).toList();
    if (octets.any((o) => o == null || o < 0 || o > 255)) return false;
    final a = octets[0]!;
    final b = octets[1]!;
    return a == 127 ||
        a == 10 ||
        a == 0 ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168) ||
        (a == 169 && b == 254);
  }

  static bool isAllowedImageMime(String contentType) {
    final mime = contentType.split(';').first.trim().toLowerCase();
    return const {
      'image/jpeg',
      'image/jpg',
      'image/png',
      'image/webp',
      'image/gif',
      'image/avif',
    }.contains(mime);
  }

  static bool hasValidImageMagicBytes(Uint8List bytes) {
    if (bytes.length < 12) return false;
    // JPEG
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) return true;
    // PNG
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return true;
    }
    // GIF87a / GIF89a
    final head6 = String.fromCharCodes(bytes.sublist(0, 6));
    if (head6 == 'GIF87a' || head6 == 'GIF89a') return true;
    // WebP: RIFF....WEBP
    if (String.fromCharCodes(bytes.sublist(0, 4)) == 'RIFF' &&
        String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP') {
      return true;
    }
    // AVIF
    if (String.fromCharCodes(bytes.sublist(4, 8)) == 'ftyp') {
      final brand = String.fromCharCodes(bytes.sublist(8, 12));
      if (brand == 'avif' || brand == 'avis') return true;
    }
    return false;
  }
}

class _BreakerState {
  int failures = 0;
  DateTime? trippedUntil;
  String? lastReason;
}

class CircuitBreaker {
  final int threshold;
  final Duration cooldown;
  final Map<String, _BreakerState> _states = {};

  CircuitBreaker({
    this.threshold = 3,
    this.cooldown = const Duration(minutes: 10),
  });

  String? isTripped(String sourceId) {
    final entry = _states[sourceId];
    if (entry == null) return null;
    if (entry.trippedUntil != null) {
      if (DateTime.now().isBefore(entry.trippedUntil!)) {
        return entry.lastReason ?? 'Source temporarily paused due to anomalies';
      }
      entry.trippedUntil = null;
      entry.failures = 0;
    }
    return null;
  }

  void recordSuccess(String sourceId) {
    final entry = _states[sourceId];
    if (entry != null) {
      entry.failures = 0;
      entry.trippedUntil = null;
      entry.lastReason = null;
    }
  }

  void recordFailure(String sourceId, String reason) {
    final entry = _states.putIfAbsent(sourceId, () => _BreakerState());
    entry.failures++;
    entry.lastReason = reason;
    if (entry.failures >= threshold) {
      entry.trippedUntil = DateTime.now().add(cooldown);
    }
  }
}
