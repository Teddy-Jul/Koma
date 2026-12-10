import 'package:flutter/foundation.dart';

import '../engine/compare.dart';
import '../engine/custom_source.dart';
import '../engine/manga_source.dart';
import '../engine/webview_fetcher.dart';
import '../models/manga.dart';
import 'app_logger.dart';
import 'local_db.dart';

class MangaListResult {
  final List<MangaSummary> items;
  final List<String> warnings;

  const MangaListResult({required this.items, required this.warnings});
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
  final Map<String, _CacheEntry<List<MangaSummary>>> _listCache = {};
  final Map<String, _CacheEntry<MangaDetail>> _detailCache = {};
  final Map<String, _CacheEntry<ChapterPages>> _pagesCache = {};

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
    final cfg = await buildCustomConfigFromUrl(
      rawUrl: url,
      name: name,
      langs: langs,
    );
    await SourceRegistry.instance.installCustom(cfg);
    sourcesRevision.value++;
    AppLogger.instance.info(
      'SOURCES',
      'Added custom site: ${cfg.name} (${cfg.preset.name})',
    );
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

      final key = 'list:$source:$trimmed:$page:${langs.join(',')}';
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
    final filtered =
        trimmed.isNotEmpty ? _filterByRelevance(merged, trimmed) : merged;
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

    final key = 'detail:$sourceId:$mangaId:${langs.join(',')}';
    if (!forceRefresh) {
      final cached = _detailCache[key];
      if (cached != null && cached.isValid) return cached.value;
      final persisted = await LocalDb.instance.getCachedMangaDetail(
        sourceId,
        mangaId,
        langs,
      );
      if (persisted != null) {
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

    final key = 'pages:$sourceId:$chapterId';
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
}
