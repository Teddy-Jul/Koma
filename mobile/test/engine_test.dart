import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:komik_reader/engine/compare.dart';
import 'package:komik_reader/engine/custom_source.dart';
import 'package:komik_reader/engine/security.dart';
import 'package:komik_reader/engine/source_extension.dart';
import 'package:komik_reader/models/manga.dart';
import 'package:komik_reader/services/app_logger.dart';
import 'package:komik_reader/services/backup_service.dart';
import 'package:komik_reader/services/single_issue_service.dart';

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

  test('mergeAndCompare deduplicates using altTitles (e.g. Magic Emperor)', () {
    const mangadex = MangaSummary(
      id: 'md-magic',
      sourceId: 'mangadex',
      sourceName: 'MangaDex',
      title: 'The Servant Is the Demon King?!',
      coverUrl: '',
      chapterNumber: 0.0,
      mangaType: 'Manhua',
      langs: ['en'],
      altTitles: ['Magic Emperor', 'Demonic Emperor'],
    );
    const manhuaplus = MangaSummary(
      id: 'mp-magic',
      sourceId: 'manhuaplus',
      sourceName: 'ManhuaPlus',
      title: 'Magic Emperor',
      coverUrl: '',
      latestChapter: 'Chapter 945',
      chapterNumber: 945.0,
      mangaType: 'Manhua',
      langs: ['en'],
    );

    final merged = mergeAndCompare([mangadex, manhuaplus]);
    expect(merged.length, 1);
    expect(merged.first.sourceId, 'manhuaplus');
    expect(merged.first.chapterNumber, 945.0);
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

  test('collectDistinctGenres merges singular/plural variants like Romance/Romances', () {
    const a = MangaSummary(
      id: '1',
      sourceId: 's1',
      sourceName: 'S1',
      title: 'A',
      coverUrl: '',
      chapterNumber: 1,
      mangaType: 'Manga',
      langs: ['en'],
      genres: ['Romances', 'Action'],
    );
    const b = MangaSummary(
      id: '2',
      sourceId: 's2',
      sourceName: 'S2',
      title: 'B',
      coverUrl: '',
      chapterNumber: 1,
      mangaType: 'Manga',
      langs: ['en'],
      genres: ['Romance', 'Actions', 'Fantasy'],
    );
    final distinct = collectDistinctGenres([a, b]);
    expect(distinct.length, 3);
    expect(distinct['romance'], 'Romance');
    expect(distinct['action'], 'Action');
    expect(distinct['fantasy'], 'Fantasy');
  });

  test('SecurityGuard blocks IPv6 private/mapped IPs and unsafe WebView schemes', () {
    expect(
      () => SecurityGuard.validateExternalUrl('http://[::ffff:127.0.0.1]/admin'),
      throwsArgumentError,
    );
    expect(
      () => SecurityGuard.validateExternalUrl('http://[fe80::1]/meta'),
      throwsArgumentError,
    );
    expect(
      () => SecurityGuard.validateExternalUrl('http://[fc00::1]/internal'),
      throwsArgumentError,
    );
    expect(SecurityGuard.isSafeNavigationUrl('file:///etc/passwd'), isFalse);
    expect(SecurityGuard.isSafeNavigationUrl('intent://scan/#Intent;end'), isFalse);
    expect(SecurityGuard.isSafeNavigationUrl('https://example.com/manga'), isTrue);
  });

  test('AppLogger.redact strips Cookie, Authorization, and Bearer tokens', () {
    const raw = 'Failed: Cookie: cf_clearance=secret123; Authorization: Bearer abc.def.ghi';
    final clean = AppLogger.redact(raw);
    expect(clean.contains('secret123'), isFalse);
    expect(clean.contains('abc.def.ghi'), isFalse);
    expect(clean.contains('[REDACTED]'), isTrue);
  });

  test('parseUpdatedAt parses ISO, epoch, and EN/ID relative timestamps', () {
    final now = DateTime(2026, 12, 11, 14, 30);
    expect(
      parseUpdatedAt('2026-12-11T10:00:00Z')?.toUtc(),
      DateTime.utc(2026, 12, 11, 10, 0),
    );
    expect(
      parseUpdatedAt(1700000000)?.toUtc(),
      DateTime.fromMillisecondsSinceEpoch(1700000000 * 1000, isUtc: true),
    );
    expect(
      parseUpdatedAt('37 menit lalu', now: now),
      DateTime(2026, 12, 11, 13, 53),
    );
    expect(
      parseUpdatedAt('2h ago', now: now),
      DateTime(2026, 12, 11, 12, 30),
    );
    expect(
      parseUpdatedAt('Yesterday', now: now),
      DateTime(2026, 12, 10, 14, 30),
    );
  });

  test('mergeAndCompare breaks chapter ties using newer updatedAt', () {
    final older = MangaSummary(
      id: '1',
      sourceId: 'src_a',
      sourceName: 'Source A',
      title: 'Solo Leveling',
      coverUrl: 'a.jpg',
      latestChapter: 'Ch. 100',
      chapterNumber: 100,
      mangaType: 'Manhwa',
      langs: ['en'],
      updatedAt: DateTime(2026, 12, 10, 10),
    );
    final newer = MangaSummary(
      id: '2',
      sourceId: 'src_b',
      sourceName: 'Source B',
      title: 'Solo Leveling',
      coverUrl: 'b.jpg',
      latestChapter: 'Ch. 100',
      chapterNumber: 100,
      mangaType: 'Manhwa',
      langs: ['en'],
      updatedAt: DateTime(2026, 12, 11, 14),
    );
    final merged = mergeAndCompare([older, newer]);
    expect(merged.length, 1);
    expect(merged.first.sourceId, 'src_b');
  });

  test('orderByRecencyWithFallback sorts dated items newest-first and interleaves undated', () {
    final dOld = MangaSummary(
      id: '1',
      sourceId: 's1',
      sourceName: 'S1',
      title: 'Old',
      coverUrl: '',
      chapterNumber: 10,
      mangaType: 'Manga',
      langs: ['en'],
      updatedAt: DateTime(2026, 12, 10),
    );
    final dNew = MangaSummary(
      id: '2',
      sourceId: 's1',
      sourceName: 'S1',
      title: 'New',
      coverUrl: '',
      chapterNumber: 12,
      mangaType: 'Manga',
      langs: ['en'],
      updatedAt: DateTime(2026, 12, 11, 12),
    );
    const noDate = MangaSummary(
      id: '3',
      sourceId: 's2',
      sourceName: 'S2',
      title: 'NoDate',
      coverUrl: '',
      chapterNumber: 5,
      mangaType: 'Manga',
      langs: ['en'],
    );
    final ordered = orderByRecencyWithFallback([dOld, noDate, dNew]);
    expect(ordered.first.id, '2');
    expect(ordered.any((m) => m.id == '3'), isTrue);
  });

  test('BackupCrypto encrypts payload without plaintext exposure and decrypts', () async {
    final payload = {
      'version': 1,
      'bookmarks': [
        {'title': 'Secret Test Manga', 'source_id': 'src_1', 'manga_id': 'm1'},
      ],
    };
    final encrypted = await BackupCrypto.encryptPayload(payload, 'my-strong-pass');
    expect(encrypted.contains('Secret Test Manga'), isFalse);

    final envelope = Map<String, dynamic>.from(jsonDecode(encrypted) as Map);
    expect(BackupCrypto.isEncryptedEnvelope(envelope), isTrue);
    expect(envelope['cipher'], 'AES-256-GCM');

    final decrypted = await BackupCrypto.decryptEnvelope(envelope, 'my-strong-pass');
    expect((decrypted['bookmarks'] as List).first['title'], 'Secret Test Manga');
  });

  test('BackupCrypto rejects wrong password and tampered ciphertext', () async {
    final payload = {'version': 1, 'bookmarks': []};
    final encrypted = await BackupCrypto.encryptPayload(payload, 'pass-123');
    final envelope = Map<String, dynamic>.from(jsonDecode(encrypted) as Map);

    await expectLater(
      () => BackupCrypto.decryptEnvelope(envelope, 'wrong-pass'),
      throwsFormatException,
    );

    final rawBytes = base64Decode(envelope['data'] as String);
    rawBytes[0] = rawBytes[0] ^ 0xFF;
    envelope['data'] = base64Encode(rawBytes);

    await expectLater(
      () => BackupCrypto.decryptEnvelope(envelope, 'pass-123'),
      throwsFormatException,
    );
  });

  test('SingleIssueService ignores series detail page thumbnails', () {
    final imgs = List.generate(
      14,
      (i) => '<img src="https://example.com/uploads/rec-$i.jpg" />',
    ).join();
    final doc = html_parser.parse('''
      <html><body>
        <main>
          <div class="infox"><h1>Example Series</h1></div>
          <div class="listeps"></div>
          <div class="related">$imgs</div>
        </main>
      </body></html>
    ''');
    final detected = SingleIssueService.instance.detectSingleIssueChapter(
      doc: doc,
      cleanMangaId: 'example-series',
      loadedDetailUrl: 'https://example.com/komik/example-series/',
      baseUrl: 'https://example.com',
      defaultLang: 'id',
    );
    expect(detected, isNull);
  });

  test('SingleIssueService detects direct panels inside reader container', () {
    final doc = html_parser.parse('''
      <html><body>
        <div id="readerarea">
          <img src="https://example.com/pages/01.jpg" />
          <img src="https://example.com/pages/02.jpg" />
          <img src="https://example.com/pages/03.jpg" />
        </div>
      </body></html>
    ''');
    final detected = SingleIssueService.instance.detectSingleIssueChapter(
      doc: doc,
      cleanMangaId: 'oneshot-sample',
      loadedDetailUrl: 'https://example.com/oneshot-sample/',
      baseUrl: 'https://example.com',
      defaultLang: 'en',
    );
    expect(detected, isNotNull);
    expect(detected!.title, 'Single Issue (3 pages)');
  });

  test('SourceExtensionConfig validates pack and blocks SSRF or unsafe headers', () {
    final ext = SourceExtensionConfig.fromJson({
      'id': 'ext_sample',
      'name': 'Sample Comic',
      'base_url': 'https://example.com/',
      'langs': ['id', 'en'],
      'version': '1.2.0',
      'preset': 'mangaStream',
      'url_templates': {
        'latest': '/latest?page={page}',
        'search': 'https://example.com/search?q={query}',
        'bad_js': 'javascript:alert(1)',
      },
      'selectors': {
        'card': '.bs',
        'chapterLink': '.episodelist a',
      },
      'headers': {
        'Referer': 'https://example.com/',
        'Cookie': 'session=secret',
        'Authorization': 'Bearer abc',
      },
      'rate_limit_ms': 250,
    });

    expect(ext.baseUrl, 'https://example.com');
    expect(ext.urlTemplates.containsKey('latest'), isTrue);
    expect(ext.urlTemplates.containsKey('bad_js'), isFalse);
    expect(ext.headers['Referer'], 'https://example.com/');
    expect(ext.headers.containsKey('Cookie'), isFalse);
    expect(ext.headers.containsKey('Authorization'), isFalse);

    final custom = ext.toCustomSourceConfig();
    expect(custom.preset, SitePreset.mangaStream);
    expect(custom.version, '1.2.0');
    expect(custom.selectors['chapterLink'], '.episodelist a');
    expect(custom.selectors['_rateLimitMs'], '250');

    expect(
      () => SourceExtensionConfig.fromJson({
        'id': 'bad_ssrf',
        'name': 'Local',
        'base_url': 'http://127.0.0.1:8080',
      }),
      throwsArgumentError,
    );
  });

  test('SourceExtensionConfig.parseIndexJson parses index.min.json without APKs', () {
    const raw = '''
    [
      {
        "name": "Example Source",
        "pkg": "eu.kanade.tachiyomi.extension.en.example",
        "apk": "example-v1.4.2.apk",
        "lang": "en",
        "version": "1.4.2",
        "nsfw": 0,
        "sources": [
          {
            "name": "Example Site",
            "lang": "en",
            "id": "12345",
            "baseUrl": "https://example.org"
          },
          {
            "name": "Blocked Local",
            "lang": "en",
            "id": "99999",
            "baseUrl": "http://localhost:3000"
          }
        ]
      }
    ]
    ''';

    final list = SourceExtensionConfig.parseIndexJson(
      raw,
      repoBaseUrl: 'https://repo.example.net',
    );
    expect(list.length, 1);
    expect(list.first.id, 'ext_12345');
    expect(list.first.name, 'Example Site');
    expect(list.first.baseUrl, 'https://example.org');
    expect(list.first.version, '1.4.2');
    expect(
      list.first.iconUrl,
      'https://repo.example.net/icon/eu.kanade.tachiyomi.extension.en.example.png',
    );
  });

  test('SourceExtensionConfig.parseProtobufIndex decodes gzipped index.pb', () {
    List<int> lenField(int fieldNum, List<int> payload) {
      final tag = (fieldNum << 3) | 2;
      final out = <int>[];
      var t = tag;
      while (t >= 0x80) {
        out.add((t & 0x7f) | 0x80);
        t >>= 7;
      }
      out.add(t);
      var l = payload.length;
      while (l >= 0x80) {
        out.add((l & 0x7f) | 0x80);
        l >>= 7;
      }
      out.add(l);
      out.addAll(payload);
      return out;
    }

    final srcMsg = [
      (1 << 3) | 0, 123, // id = 123
      ...lenField(2, utf8.encode('Proto Sample')),
      ...lenField(3, utf8.encode('id')),
      ...lenField(4, utf8.encode('https://proto.example.com')),
    ];
    final extMsg = [
      ...lenField(1, utf8.encode('Proto Pack')),
      ...lenField(2, utf8.encode('org.example.proto.id.sample')),
      ...lenField(4, utf8.encode('id')),
      ...lenField(6, utf8.encode('2.0.1')),
      (7 << 3) | 0, 0, // nsfw = 0
      ...lenField(8, srcMsg),
    ];
    final extListMsg = lenField(1, extMsg);
    final rootMsg = lenField(101, extListMsg);
    final gzBytes = Uint8List.fromList(gzip.encode(rootMsg));

    final parsed = SourceExtensionConfig.parseProtobufIndex(
      gzBytes,
      repoBaseUrl: 'https://repo.example.com',
    );
    expect(parsed.length, 1);
    expect(parsed.first.id, 'ext_123');
    expect(parsed.first.name, 'Proto Sample');
    expect(parsed.first.baseUrl, 'https://proto.example.com');
    expect(parsed.first.langs, ['id']);
    expect(parsed.first.version, '2.0.1');
    expect(
      parsed.first.iconUrl,
      'https://repo.example.com/icon/org.example.proto.id.sample.png',
    );
  });
}
