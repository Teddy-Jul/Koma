import 'dart:convert';

import '../engine/http_client.dart';
import '../engine/manga_source.dart';
import '../engine/security.dart';
import '../engine/webview_fetcher.dart';
import '../models/manga.dart';
import 'app_logger.dart';
import 'local_db.dart';
import 'privacy_service.dart';

class SimilarSeriesItem {
  final String id;
  final String title;
  final List<String> altTitles;
  final String coverUrl;
  final String subtitle;
  final String canonicalUrl;

  const SimilarSeriesItem({
    required this.id,
    required this.title,
    this.altTitles = const [],
    required this.coverUrl,
    required this.subtitle,
    required this.canonicalUrl,
  });
}

class _ReaderCacheEntry<T> {
  final T value;
  final DateTime expiresAt;

  _ReaderCacheEntry(this.value, Duration ttl)
      : expiresAt = DateTime.now().add(ttl);
  bool get isValid => DateTime.now().isBefore(expiresAt);
}

/// Handles comic details, chapter pages, and similar-series recommendations.
class ReaderService {
  ReaderService._() {
    PrivacyService.instance.registerCacheHooks(
      onClearAll: () {
        _detailCache.clear();
        _pagesCache.clear();
      },
      onClearSource: (sourceId) {
        _detailCache.removeWhere((k, _) => k.startsWith('$sourceId:'));
        _pagesCache.removeWhere((k, _) => k.startsWith('$sourceId:'));
      },
    );
  }
  static final ReaderService instance = ReaderService._();

  final Map<String, _ReaderCacheEntry<MangaDetail>> _detailCache = {};
  final Map<String, _ReaderCacheEntry<ChapterPages>> _pagesCache = {};
  final Map<String, _ReaderCacheEntry<List<SimilarSeriesItem>>> _similarCache =
      {};

  Future<MangaDetail> getMangaDetail({
    required String sourceId,
    required String mangaId,
    List<String> langs = const ['id', 'en'],
    void Function(MangaDetail partial)? onChaptersUpdated,
    bool forceRefresh = false,
  }) async {
    await SourceRegistry.instance.init();
    final registry = SourceRegistry.instance;
    final src = registry.get(sourceId);
    if (src == null) throw Exception('Unknown source: $sourceId');

    final paused = registry.breaker.isTripped(sourceId);
    if (paused != null) {
      throw Exception('Source paused for safety: $paused');
    }

    bool isUsableDetailCache(MangaDetail d) =>
        d.chapters.isNotEmpty &&
        !(d.chapters.length == 1 && d.chapters.first.id == mangaId);

    final key = 'detail:$sourceId:$mangaId:${langs.join(',')}';
    if (!forceRefresh) {
      final cached = _detailCache[key];
      if (cached != null &&
          cached.isValid &&
          isUsableDetailCache(cached.value)) {
        return cached.value;
      }
      final persisted = await LocalDb.instance.getCachedMangaDetail(
        sourceId,
        mangaId,
        langs,
      );
      if (persisted != null && isUsableDetailCache(persisted)) {
        _detailCache[key] =
            _ReaderCacheEntry(persisted, const Duration(minutes: 10));
        return persisted;
      }
    } else {
      _detailCache.remove(key);
      await LocalDb.instance.deleteCachedMangaDetail(sourceId, mangaId, langs);
    }

    try {
      final detail = await src.getMangaDetails(
        mangaId,
        langs,
        onChaptersUpdated: (partial) {
          _detailCache[key] =
              _ReaderCacheEntry(partial, const Duration(minutes: 10));
          LocalDb.instance.saveCachedMangaDetail(partial, langs).ignore();
          onChaptersUpdated?.call(partial);
        },
      );
      registry.breaker.recordSuccess(sourceId);
      _detailCache[key] =
          _ReaderCacheEntry(detail, const Duration(minutes: 10));
      LocalDb.instance.saveCachedMangaDetail(detail, langs).ignore();
      return detail;
    } catch (e) {
      registry.breaker.recordFailure(sourceId, e.toString());
      AppLogger.instance.error('SCRAPER', 'Detail failed ($sourceId/$mangaId)', e);
      rethrow;
    }
  }

  Future<ChapterPages> getChapterPages({
    required String sourceId,
    required String chapterId,
    String? mangaId,
  }) async {
    await SourceRegistry.instance.init();
    final registry = SourceRegistry.instance;
    final src = registry.get(sourceId);
    if (src == null) throw Exception('Unknown source: $sourceId');

    final paused = registry.breaker.isTripped(sourceId);
    if (paused != null) {
      throw Exception('Source paused for safety: $paused');
    }

    final key = 'pages:$sourceId:${mangaId ?? ''}:$chapterId';
    final cached = _pagesCache[key];
    if (cached != null && cached.isValid) return cached.value;

    try {
      final pages = await src.getChapterPages(chapterId, mangaId: mangaId);
      registry.breaker.recordSuccess(sourceId);
      _pagesCache[key] = _ReaderCacheEntry(pages, const Duration(minutes: 15));
      return pages;
    } catch (e) {
      registry.breaker.recordFailure(sourceId, e.toString());
      AppLogger.instance.error('SCRAPER', 'Pages failed ($sourceId/$chapterId)', e);
      rethrow;
    }
  }

  SimilarSeriesItem? _mapMangaBakaSimilar(
    Map<String, dynamic> item, {
    String? relationLabel,
    bool hideNsfw = false,
  }) {
    final id = (item['id'] ?? '').toString();
    final title = (item['title'] ?? '').toString().trim();
    if (id.isEmpty || title.isEmpty) return null;
    final rating = (item['content_rating'] ?? '').toString().toLowerCase();
    if (hideNsfw &&
        (rating == 'erotica' || rating == 'pornographic' || rating == 'nsfw')) {
      return null;
    }
    final cover = item['cover'] as Map<String, dynamic>?;
    final x250 = cover?['x250'] as Map<String, dynamic>?;
    final x150 = cover?['x150'] as Map<String, dynamic>?;
    final rawCover = cover?['raw'] as Map<String, dynamic>?;
    final coverUrl =
        (x250?['x2'] ?? x150?['x2'] ?? rawCover?['url'] ?? '').toString();
    final rawType = (item['type'] ?? '').toString().trim();
    final typeLabel = rawType.isNotEmpty
        ? '${rawType[0].toUpperCase()}${rawType.substring(1).toLowerCase()}'
        : 'Series';
    final canonical = (item['canonical_url'] ?? '').toString().trim();
    final alts = <String>[
      if ((item['romanized_title'] ?? '').toString().trim().isNotEmpty)
        item['romanized_title'].toString().trim(),
    ];
    final rawSec = item['secondary_titles'];
    if (rawSec is List) {
      for (final e in rawSec.whereType<Map<String, dynamic>>()) {
        final t = (e['title'] ?? '').toString().trim();
        if (t.isNotEmpty) alts.add(t);
      }
    } else if (rawSec is Map) {
      for (final v in rawSec.values) {
        if (v is List) {
          for (final e in v.whereType<Map<String, dynamic>>()) {
            final t = (e['title'] ?? '').toString().trim();
            if (t.isNotEmpty) alts.add(t);
          }
        }
      }
    }
    return SimilarSeriesItem(
      id: id,
      title: title,
      altTitles: alts,
      coverUrl: coverUrl,
      subtitle: relationLabel ?? typeLabel,
      canonicalUrl:
          canonical.isNotEmpty ? canonical : 'https://mangabaka.org/manga/$id',
    );
  }

  Future<List<SimilarSeriesItem>> fetchSimilarSeries({
    required String title,
    List<String> genres = const [],
    bool hideNsfw = false,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) return const [];

    final cacheKey = '${cleanTitle.toLowerCase()}|$hideNsfw';
    final cached = _similarCache[cacheKey];
    if (cached != null && cached.isValid) return cached.value;

    final out = <SimilarSeriesItem>[];
    final seenIds = <String>{};
    final normSelf =
        cleanTitle.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    const mbHeaders = <String, String>{
      'User-Agent': WebViewFetcher.sharedUserAgent,
      'Accept': 'application/json',
    };

    try {
      final q = Uri.encodeQueryComponent(cleanTitle);
      final searchUri = SecurityGuard.validateExternalUrl(
        'https://api.mangabaka.org/v1/series/search?q=$q&limit=6',
      );
      final res = await AppHttpClient.instance.client
          .get(searchUri, headers: mbHeaders)
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) {
        AppLogger.instance.warn(
          'SIMILAR',
          'MangaBaka search HTTP ${res.statusCode} for "$cleanTitle"',
        );
      }
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        final data = (decoded['data'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .toList();
        Map<String, dynamic>? topMatch;
        if (data.isNotEmpty) {
          topMatch = data.first;
          seenIds.add((topMatch['id'] ?? '').toString());
        }

        final topId = (topMatch?['id'] ?? '').toString();
        if (topId.isNotEmpty) {
          try {
            final simUri = SecurityGuard.validateExternalUrl(
              'https://api.mangabaka.org/v1/series/$topId/similar',
            );
            final simRes = await AppHttpClient.instance.client
                .get(simUri, headers: mbHeaders)
                .timeout(const Duration(seconds: 6));
            if (simRes.statusCode != 200) {
              AppLogger.instance.warn(
                'SIMILAR',
                'MangaBaka /similar HTTP ${simRes.statusCode} for id=$topId',
              );
            }
            if (simRes.statusCode == 200) {
              final simDec = jsonDecode(simRes.body) as Map<String, dynamic>;
              for (final row in (simDec['data'] as List<dynamic>? ?? [])
                  .whereType<Map<String, dynamic>>()) {
                final series = row['series'] as Map<String, dynamic>? ?? row;
                final sharedCount = row['shared_tags_total'];
                final mapped = _mapMangaBakaSimilar(
                  series,
                  relationLabel: sharedCount != null
                      ? '$sharedCount shared tags'
                      : null,
                  hideNsfw: hideNsfw,
                );
                if (mapped != null && seenIds.add(mapped.id)) {
                  out.add(mapped);
                }
              }
            }
          } catch (_) {}
        }

        final relMap = topMatch?['relationships'];
        if (out.isEmpty && relMap is Map<String, dynamic>) {
          const relLabels = <String, String>{
            'sequel': 'Sequel',
            'prequel': 'Prequel',
            'side_story': 'Side Story',
            'spin_off': 'Spin-off',
            'alternative': 'Alternative',
            'main_story': 'Main Story',
          };
          final relFutures = <Future<SimilarSeriesItem?>>[];
          for (final entry in relLabels.entries) {
            final ids = relMap[entry.key];
            if (ids is! List) continue;
            for (final rawId in ids.take(2)) {
              final sid = rawId.toString();
              if (sid.isEmpty || !seenIds.add(sid)) continue;
              if (relFutures.length >= 4) break;
              relFutures.add(() async {
                try {
                  final u = SecurityGuard.validateExternalUrl(
                    'https://api.mangabaka.org/v1/series/$sid',
                  );
                  final r = await AppHttpClient.instance.client
                      .get(u, headers: mbHeaders)
                      .timeout(const Duration(seconds: 5));
                  if (r.statusCode != 200) return null;
                  final d = jsonDecode(r.body) as Map<String, dynamic>;
                  final payload = d['data'] as Map<String, dynamic>? ?? d;
                  return _mapMangaBakaSimilar(
                    payload,
                    relationLabel: entry.value,
                    hideNsfw: hideNsfw,
                  );
                } catch (_) {
                  return null;
                }
              }());
            }
          }
          if (relFutures.isNotEmpty) {
            final resolved = await Future.wait(relFutures);
            for (final item in resolved.whereType<SimilarSeriesItem>()) {
              out.add(item);
            }
          }
        }

        for (final row in data.skip(1)) {
          if (out.length >= 8) break;
          final mapped = _mapMangaBakaSimilar(row, hideNsfw: hideNsfw);
          if (mapped == null || !seenIds.add(mapped.id)) continue;
          final normItem =
              mapped.title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
          if (normItem == normSelf) continue;
          out.add(mapped);
        }

        if (out.length < 5) {
          final matchGenres = (topMatch?['genres'] as List<dynamic>? ?? [])
              .map((e) => e.toString().replaceAll('_', ' ').trim())
              .where((e) => e.isNotEmpty)
              .toList();
          final seedGenre = genres.isNotEmpty
              ? genres.first
              : (matchGenres.isNotEmpty ? matchGenres.first : '');
          if (seedGenre.isNotEmpty) {
            final gq = Uri.encodeQueryComponent(seedGenre);
            final gUri = SecurityGuard.validateExternalUrl(
              'https://api.mangabaka.org/v1/series/search?q=$gq&limit=8',
            );
            final gRes = await AppHttpClient.instance.client
                .get(gUri, headers: mbHeaders)
                .timeout(const Duration(seconds: 5));
            if (gRes.statusCode == 200) {
              final gDec = jsonDecode(gRes.body) as Map<String, dynamic>;
              for (final row in (gDec['data'] as List<dynamic>? ?? [])
                  .whereType<Map<String, dynamic>>()) {
                if (out.length >= 8) break;
                final mapped = _mapMangaBakaSimilar(row, hideNsfw: hideNsfw);
                if (mapped == null || !seenIds.add(mapped.id)) continue;
                final normItem = mapped.title
                    .toLowerCase()
                    .replaceAll(RegExp(r'[^a-z0-9]'), '');
                if (normItem == normSelf) continue;
                out.add(mapped);
              }
            }
          }
        }
      }
    } catch (e) {
      AppLogger.instance.warn('SIMILAR', 'MangaBaka fetch error: $e');
    }

    if (out.isNotEmpty) {
      _similarCache[cacheKey] =
          _ReaderCacheEntry(out, const Duration(minutes: 30));
    }
    return out;
  }

  Future<List<MangaSummary>> findSimilarInInstalledSources({
    required String title,
    String? preferredSourceId,
    List<String> genres = const [],
    List<String> langs = const ['id', 'en'],
    bool hideNsfw = false,
    bool deduplicateTitles = true,
  }) async {
    final recs = await fetchSimilarSeries(
      title: title,
      genres: genres,
      hideNsfw: hideNsfw,
    );
    if (recs.isEmpty) {
      AppLogger.instance.info('SIMILAR', 'No MangaBaka recs for "$title"');
      return const [];
    }

    await SourceRegistry.instance.init();
    final registry = SourceRegistry.instance;
    final enabledSources = registry
        .listInfos()
        .where((s) =>
            s.enabled &&
            s.id != 'mangabaka-org' &&
            registry.breaker.isTripped(s.id) == null)
        .toList();
    if (preferredSourceId != null) {
      enabledSources.sort((a, b) {
        if (a.id == preferredSourceId) return -1;
        if (b.id == preferredSourceId) return 1;
        return 0;
      });
    }
    if (enabledSources.isEmpty) return const [];

    String norm(String s) =>
        s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

    final matched = <MangaSummary>[];
    final deadline = DateTime.now().add(const Duration(seconds: 8));

    Future<MangaSummary?> matchInSource(
      SourceStatusInfo srcInfo,
      SimilarSeriesItem sim,
    ) async {
      final src = registry.get(srcInfo.id);
      if (src == null) return null;
      final queries = <String>[
        sim.title,
        ...sim.altTitles
            .where((a) =>
                a.isNotEmpty &&
                RegExp(r'[a-zA-Z]').hasMatch(a) &&
                norm(a) != norm(sim.title))
            .take(1),
      ];
      final candidateNorms = <String>{
        norm(sim.title),
        ...sim.altTitles.map(norm).where((n) => n.isNotEmpty),
      };
      for (final qStr in queries) {
        if (DateTime.now().isAfter(deadline)) return null;
        try {
          final hits = await src
              .search(qStr, 1, langs)
              .timeout(const Duration(seconds: 4));
          for (final item in hits) {
            final itemNorms = <String>{
              norm(item.title),
              ...item.altTitles.map(norm).where((n) => n.isNotEmpty),
            };
            final hasMatch = candidateNorms.any((cn) => itemNorms.any((inm) =>
                inm == cn ||
                (cn.length >= 6 && inm.contains(cn)) ||
                (inm.length >= 6 && cn.contains(inm))));
            if (hasMatch) return item;
          }
        } catch (_) {}
      }
      return null;
    }

    final topRecs = recs.take(6).toList();
    final allHits = await Future.wait([
      for (final srcInfo in enabledSources)
        for (final sim in topRecs)
          matchInSource(srcInfo, sim).timeout(
            const Duration(seconds: 5),
            onTimeout: () => null,
          ),
    ]);
    final validHits = allHits.whereType<MangaSummary>().toList();
    validHits.sort((a, b) {
      if (preferredSourceId != null) {
        final aPref = a.sourceId == preferredSourceId ? 1 : 0;
        final bPref = b.sourceId == preferredSourceId ? 1 : 0;
        if (bPref != aPref) return bPref.compareTo(aPref);
      }
      return b.chapterNumber.compareTo(a.chapterNumber);
    });
    final seenKeys = <String>{};
    for (final hit in validHits) {
      final n = norm(hit.title);
      if (n.isEmpty || n == norm(title)) continue;
      final dedupKey = deduplicateTitles ? n : '${hit.sourceId}:$n';
      if (seenKeys.add(dedupKey)) {
        matched.add(hit);
      }
    }

    AppLogger.instance.info(
      'SIMILAR',
      'MangaBaka recs=${recs.length} for "$title", matched=${matched.length} across ${enabledSources.length} sources',
    );
    return matched;
  }
}
