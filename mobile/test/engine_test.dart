import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:komik_reader/engine/compare.dart';
import 'package:komik_reader/engine/security.dart';
import 'package:komik_reader/models/manga.dart';

void main() {
  test('mergeAndCompare picks the source with more chapters', () {
    const komiku = MangaSummary(
      id: 'solo-komiku',
      sourceId: 'komiku',
      sourceName: 'Komiku',
      title: 'Solo Leveling',
      coverUrl: '',
      latestChapter: 'Ch. 50',
      chapterNumber: 50.0,
      mangaType: 'Manhwa',
      langs: ['id'],
    );
    const keikomik = MangaSummary(
      id: 'solo-kei',
      sourceId: 'keikomik',
      sourceName: 'KeiKomik',
      title: 'Solo Leveling (Official)',
      coverUrl: '',
      latestChapter: 'Ch. 60',
      chapterNumber: 60.0,
      mangaType: 'Manhwa',
      langs: ['id'],
    );

    final merged = mergeAndCompare([komiku, keikomik]);
    expect(merged.length, 1);
    expect(merged.first.sourceId, 'keikomik');
    expect(merged.first.chapterNumber, 60.0);
    expect(merged.first.alternatives.length, 2);
  });

  test('SecurityGuard blocks SSRF URLs and fake PNG payloads', () {
    expect(
      () => SecurityGuard.validateExternalUrl('http://127.0.0.1:8080/admin'),
      throwsArgumentError,
    );
    expect(
      () => SecurityGuard.validateExternalUrl('http://192.168.1.5/test'),
      throwsArgumentError,
    );
    expect(
      SecurityGuard.validateExternalUrl('https://komiku.id/').host,
      'komiku.id',
    );

    expect(SecurityGuard.isAllowedImageMime('image/png'), isTrue);
    expect(SecurityGuard.isAllowedImageMime('image/svg+xml'), isFalse);
    expect(SecurityGuard.isAllowedImageMime('text/html'), isFalse);

    final fakePng = Uint8List.fromList('<script>alert(1)</script>'.codeUnits);
    expect(SecurityGuard.hasValidImageMagicBytes(fakePng), isFalse);

    final validPng = Uint8List.fromList(
      [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D],
    );
    expect(SecurityGuard.hasValidImageMagicBytes(validPng), isTrue);
  });

  test('CircuitBreaker trips after threshold and resets on success', () {
    final cb = CircuitBreaker(threshold: 2, cooldown: const Duration(minutes: 5));
    expect(cb.isTripped('komiku'), isNull);
    cb.recordFailure('komiku', 'HTTP 503');
    expect(cb.isTripped('komiku'), isNull);
    cb.recordFailure('komiku', 'HTTP 503');
    expect(cb.isTripped('komiku'), isNotNull);
    cb.recordSuccess('komiku');
    expect(cb.isTripped('komiku'), isNull);
  });
}
