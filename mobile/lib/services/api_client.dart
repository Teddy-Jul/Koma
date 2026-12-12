import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../engine/compare.dart';
import '../engine/custom_source.dart';
import '../engine/http_client.dart';
import '../engine/manga_source.dart';
import '../engine/security.dart';
import '../engine/webview_fetcher.dart';
import '../models/manga.dart';
import 'app_logger.dart';
import 'local_db.dart';

class MangaListResult {
  final List<MangaSummary> items;
  final List<String> warnings;

  const MangaListResult({required this.items, required this.warnings});
}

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

class _CacheEntry<T> {
  final T value;
  final DateTime expiresAt;

  _CacheEntry(this.value, Duration ttl) : expiresAt = DateTime.now().add(ttl);
  bool get isValid => DateTime.now().isBefore(expiresAt);
}

/// Standalone on-device client powered by SourceRegistry (no PC/server needed).
class ApiClient {
  ApiClient._();
  static final ApiClient instance = ApiClient._();

  final ValueNotifier<int> sourcesRevision = ValueNotifier<int>(0);
  final ValueNotifier<int> langsRevision = ValueNotifier<int>(0);
  final ValueNotifier<int> nsfwRevision = ValueNotifier<int>(0);
  final Map<String, _CacheEntry<List<MangaSummary>>> _listCache = {};
  final Map<String, _CacheEntry<MangaDetail>> _detailCache = {};
  final Map<String, _CacheEntry<ChapterPages>> _pagesCache = {};
  final Map<String, _CacheEntry<List<SimilarSeriesItem>>> _similarCache = {};

  Future<void> init() async {
    await SourceRegistry.instance.init();
    AppLogger.instance.info('ENGINE', 'App initialized');
  }

  Map<String, String> imageHeadersFor(String sourceId) {
    return SourceRegistry.instance.get(sourceId)?.imageHeaders ??
        const {'User-Agent': 'KomaReader/1.0'};
  }

  void clearCacheForSource(String sourceId) {
    _listCache.removeWhere((k, _) => k.startsWith('list:$sourceId:'));
    SourceRegistry.instance.breaker.recordSuccess(sourceId);
  }

  void clearListCache() {
    _listCache.clear();
  }

  Future<void> clearAllCookies() async {
    await WebViewFetcher.instance.clearAllCookies();
    SourceRegistry.instance.clearAllCachedCookies();
    _listCache.clear();
    _detailCache.clear();
    _pagesCache.clear();
    AppLogger.instance.info('PRIVACY', 'Cleared all WebView and source cookies');
  }

  Future<void> clearCookiesForSources(Set<String> sourceIds) async {
    if (sourceIds.isEmpty) return;
    await SourceRegistry.instance.init();
    final allInfos = SourceRegistry.instance.listInfos();
    final clearUrls = <String>[];
    final keepUrls = <String>[];
    for (final info in allInfos) {
      if (sourceIds.contains(info.id)) {
        clearUrls.add(info.baseUrl);
      } else {
        keepUrls.add(info.baseUrl);
      }
    }
    await WebViewFetcher.instance.clearCookiesExcept(
      clearUrls: clearUrls,
      keepUrls: keepUrls,
    );
    var cleared = 0;
    for (final id in sourceIds) {
      final src = SourceRegistry.instance.get(id);
      if (src == null) continue;
      src.clearCachedCookies();
      clearCacheForSource(id);
      _detailCache.removeWhere((k, _) => k.startsWith('$id:'));
      _pagesCache.removeWhere((k, _) => k.startsWith('$id:'));
      cleared++;
    }
    AppLogger.instance.info(
      'PRIVACY',
      'Cleared cookies and cache for $cleared selected source(s)',
    );
  }

  Future<List<SourceStatusInfo>> getSources() async {
    await SourceRegistry.instance.init();
    return SourceRegistry.instance.listInfos();
  }

  Future<void> addCustomUrl({
    required String url,
    String? name,
    List<String>? langs,
  }) async {
    await SourceRegistry.instance.init();
    final uri = SecurityGuard.validateExternalUrl(
      url.trim().contains('://') ? url.trim() : 'https://${url.trim()}',
    );
    final host = uri.host.replaceFirst(RegExp(r'^www\.'), '').toLowerCase();
    final id = host.replaceAll(RegExp(r'[^a-z0-9]+'), '-');
    final displayName = (name != null && name.trim().isNotEmpty)
        ? name.trim()
        : host;
    final cleanLangs = (langs == null || langs.isEmpty) ? ['en', 'id'] : langs;
    final initialCfg = CustomSourceConfig(
      id: id,
      name: displayName,
      baseUrl: '${uri.scheme}://${uri.host}',
      langs: cleanLangs,
      description: 'Custom site ($host)',
      preset: SitePreset.generic,
    );
    await SourceRegistry.instance.installCustom(initialCfg);
    sourcesRevision.value++;
    AppLogger.instance.info(
      'SOURCES',
      'Added custom site: ${initialCfg.name} (pending auto-detect)',
    );

    unawaited(() async {
      try {
        final detected = await buildCustomConfigFromUrl(
          rawUrl: url,
          name: name,
          langs: langs,
        ).timeout(const Duration(seconds: 15));
        await SourceRegistry.instance.installCustom(detected);
        sourcesRevision.value++;
        AppLogger.instance.info(
          'SOURCES',
          'Auto-detected custom site: ${detected.name} (${detected.preset.name})',
        );
      } catch (_) {
        // Keep initial config even if site blocks background auto-detect (e.g. Turnstile).
      }
    }());
  }

  Future<void> updateCustomUrl({
    required String existingId,
    required String url,
    required String name,
    List<String>? langs,
  }) async {
    await SourceRegistry.instance.init();
    final existing = SourceRegistry.instance.get(existingId);
    final existingSelectors = existing is CustomSiteSource
        ? Map<String, String>.from(existing.config.selectors)
        : <String, String>{};
    final built = await buildCustomConfigFromUrl(
      rawUrl: url,
      name: name,
      langs: langs,
    );
    final mergedSelectors = <String, String>{
      if (existing is CustomSiteSource && existing.config.baseUrl == built.baseUrl)
        ...existingSelectors,
      ...built.selectors,
    };
    if (!built.selectors.containsKey('latestPath')) {
      mergedSelectors.remove('latestPath');
    }
    if (!built.selectors.containsKey('searchPath')) {
      mergedSelectors.remove('searchPath');
    }
    final updated = CustomSourceConfig(
      id: existingId,
      name: name.trim().isNotEmpty ? name.trim() : built.name,
      baseUrl: built.baseUrl,
      langs: built.langs,
      description: built.description,
      preset: built.preset,
      selectors: mergedSelectors,
    );
    await SourceRegistry.instance.installCustom(updated);
    clearCacheForSource(existingId);
    sourcesRevision.value++;
    AppLogger.instance.info(
      'SOURCES',
      'Updated source $existingId: ${updated.name} (${updated.baseUrl})',
    );
  }

  Future<void> removeSource(String id) async {
    final removed = await SourceRegistry.instance.removeCustom(id);
    if (!removed) {
      throw Exception('Source not found');
    }
    await LocalDb.instance.setSourceIncognito(id, false);
    clearCacheForSource(id);
    sourcesRevision.value++;
    AppLogger.instance.info('SOURCES', 'Removed source: $id');
  }

  Future<MangaListResult> getMangaList({
    String source = 'all',
    String query = '',
    int page = 1,
    List<String> langs = const ['id', 'en'],
    Set<String>? allowedSources,
    bool compare = true,
  }) async {
    await SourceRegistry.instance.init();
    final registry = SourceRegistry.instance;
    final trimmed = query.trim();

    if (source != 'all') {
      final src = registry.get(source);
      if (src == null) throw Exception('Unknown source: $source');

      final paused = registry.breaker.isTripped(source);
      if (paused != null) {
        return MangaListResult(
          items: const [],
          warnings: ['$source: Paused for safety ($paused)'],
        );
      }

      final key =
          'list:$source:$trimmed:$page:${langs.join(',')}:${src.activeSort}:${src.activeType}';
      final cached = _listCache[key];
      if (cached != null && cached.isValid) {
        return MangaListResult(items: cached.value, warnings: const []);
      }

      try {
        final rawItems = trimmed.isEmpty
            ? await src.getLatest(page, langs)
            : await src.search(trimmed, page, langs);
        final items = trimmed.isNotEmpty
            ? _filterByRelevance(rawItems, trimmed)
            : rawItems;
        registry.breaker.recordSuccess(source);
        _listCache[key] = _CacheEntry(items, const Duration(minutes: 5));
        return MangaListResult(items: items, warnings: const []);
      } catch (e) {
        registry.breaker.recordFailure(source, e.toString());
        AppLogger.instance.warn('SCRAPER', '$source failed: $e');
        return MangaListResult(items: const [], warnings: ['$source: $e']);
      }
    }

    // Combined mode across all enabled sources matching the user's languages.
    // Keep source order deterministic so refreshing does not shuffle results
    // based on which website responds fastest.
    final sources = (registry.enabledForLangs(langs)
          ..sort((a, b) => a.info.id.compareTo(b.info.id)))
        .where((s) =>
            allowedSources == null ||
            allowedSources.isEmpty ||
            allowedSources.contains(s.info.id))
        .toList();
    final perSource = List<List<MangaSummary>>.filled(sources.length, const []);
    final warnings = <String>[];

    await Future.wait(
      List.generate(sources.length, (idx) async {
        final src = sources[idx];
        final id = src.info.id;
        final paused = registry.breaker.isTripped(id);
        if (paused != null) {
          warnings.add('$id: Paused ($paused)');
          return;
        }
        final key = 'list:$id:$trimmed:$page:${langs.join(',')}';
        final cached = _listCache[key];
        if (cached != null && cached.isValid) {
          perSource[idx] = cached.value;
          return;
        }
        try {
          final items = trimmed.isEmpty
              ? await src.getLatest(page, langs)
              : await src.search(trimmed, page, langs);
          registry.breaker.recordSuccess(id);
          _listCache[key] = _CacheEntry(items, const Duration(minutes: 5));
          perSource[idx] = items;
        } catch (e) {
          registry.breaker.recordFailure(id, e.toString());
          AppLogger.instance.warn('SCRAPER', '$id failed: $e');
          warnings.add('$id: $e');
        }
      }),
    );

    // Interleave items across sources in deterministic order
    final allItems = <MangaSummary>[];
    var maxLen = 0;
    for (final list in perSource) {
      if (list.length > maxLen) maxLen = list.length;
    }
    for (var i = 0; i < maxLen; i++) {
      for (final list in perSource) {
        if (i < list.length) allItems.add(list[i]);
      }
    }

    final merged = compare ? mergeAndCompare(allItems) : allItems;
    final ordered =
        (compare && trimmed.isEmpty) ? orderByRecencyWithFallback(merged) : merged;
    final filtered =
        trimmed.isNotEmpty ? _filterByRelevance(ordered, trimmed) : ordered;
    final finalItems = await Future.wait(
      filtered.map((item) async {
        if (item.latestChapter != null && item.latestChapter!.isNotEmpty) {
          return item;
        }
        final cached = await LocalDb.instance.getCachedMangaDetail(
          item.sourceId,
          item.id,
          langs,
        );
        if (cached != null && cached.chapters.isNotEmpty) {
          final latest = cached.chapters.first;
          final num = double.tryParse(latest.number) ?? 0.0;
          return item.copyWith(
            latestChapter: 'Chapter ${latest.number}',
            chapterNumber: num,
          );
        }
        return item;
      }),
    );
    return MangaListResult(items: finalItems, warnings: warnings);
  }

  /// Search all enabled sources for a specific manga title so MangaDetailScreen
  /// can show every website that carries this comic, even if it was not on their
  /// latest homepage feed.
  Future<List<SourceMatch>> findCrossSourceMatches({
    required String title,
    required List<String> langs,
  }) async {
    await SourceRegistry.instance.init();
    final sources = SourceRegistry.instance.enabledForLangs(langs);
    final targetKey = normalizeTitle(title);
    if (targetKey.isEmpty) return const [];

    final matches = <SourceMatch>[];
    await Future.wait(
      sources.map((src) async {
        final id = src.info.id;
        if (SourceRegistry.instance.breaker.isTripped(id) != null) return;
        try {
          final items = await src.search(title, 1, langs);
          for (final item in items) {
            final keys = <String>[
              normalizeTitle(item.title),
              ...item.altTitles.map(normalizeTitle),
            ];
            if (keys.contains(targetKey)) {
              matches.add(
                SourceMatch(
                  sourceId: item.sourceId,
                  sourceName: item.sourceName,
                  mangaId: item.id,
                  latestChapter: item.latestChapter,
                  chapterNumber: item.chapterNumber,
                ),
              );
              break;
            }
          }
        } catch (_) {}
      }),
    );

    matches.sort((a, b) => b.chapterNumber.compareTo(a.chapterNumber));
    return matches;
  }

  /// Filter out unrelated sidebar/recommended cards scraped during search and
  /// rank exact/token title matches first.
  List<MangaSummary> _filterByRelevance(
    List<MangaSummary> items,
    String query,
  ) {
    final tokens = query
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((t) => t.length >= 2)
        .toList();
    if (tokens.isEmpty) return items;

    final scored = <({MangaSummary item, int score})>[];
    final qLower = query.toLowerCase();

    for (final item in items) {
      final haystack = [
        item.title,
        ...item.altTitles,
      ].join(' ').toLowerCase();

      int score = 0;
      if (item.title.toLowerCase() == qLower) {
        score += 100;
      } else if (haystack.contains(qLower)) {
        score += 50;
      }
      for (final t in tokens) {
        if (haystack.contains(t)) score += 10;
      }
      if (score > 0) {
        scored.add((item: item, score: score));
      }
    }

    if (scored.isEmpty) return items;
    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.map((e) => e.item).toList();
  }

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
      if (cached != null && cached.isValid && isUsableDetailCache(cached.value)) {
        return cached.value;
      }
      final persisted = await LocalDb.instance.getCachedMangaDetail(
        sourceId,
        mangaId,
        langs,
      );
      if (persisted != null && isUsableDetailCache(persisted)) {
        _detailCache[key] = _CacheEntry(persisted, const Duration(minutes: 10));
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
          _detailCache[key] = _CacheEntry(partial, const Duration(minutes: 10));
          LocalDb.instance.saveCachedMangaDetail(partial, langs).ignore();
          onChaptersUpdated?.call(partial);
        },
      );
      registry.breaker.recordSuccess(sourceId);
      _detailCache[key] = _CacheEntry(detail, const Duration(minutes: 10));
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
      _pagesCache[key] = _CacheEntry(pages, const Duration(minutes: 15));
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
      canonicalUrl: canonical.isNotEmpty ? canonical : 'https://mangabaka.org/manga/$id',
    );
  }

  /// Fetches related/similar series from MangaBaka open API for [title] and [genres].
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
    final normSelf = cleanTitle.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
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

        // 1. Fallback to direct relationships if /similar returned nothing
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

        // 2. Include other matching search results (e.g. adaptations/spin-offs)
        for (final row in data.skip(1)) {
          if (out.length >= 8) break;
          final mapped = _mapMangaBakaSimilar(row, hideNsfw: hideNsfw);
          if (mapped == null || !seenIds.add(mapped.id)) continue;
          final normItem =
              mapped.title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
          if (normItem == normSelf) continue;
          out.add(mapped);
        }

        // 3. Fill remaining slots by top genre/keyword so "Readers Also Like" has recs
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
      _similarCache[cacheKey] = _CacheEntry(out, const Duration(minutes: 30));
    }
    return out;
  }

  /// Fetches MangaBaka recommendations and filters to titles available in
  /// the user's currently enabled reading sources.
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

    // Search all enabled sources in parallel (each bounded to 5s so slow sites
    // never block fast ones, and matches from all sources are included).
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
    // Prefer same source or higher chapter count when deduplicating by title.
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
