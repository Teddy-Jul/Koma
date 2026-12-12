import '../engine/compare.dart';
import '../engine/manga_source.dart';
import '../models/manga.dart';
import 'app_logger.dart';
import 'local_db.dart';
import 'privacy_service.dart';

class MangaListResult {
  final List<MangaSummary> items;
  final List<String> warnings;

  const MangaListResult({required this.items, required this.warnings});
}

class _FeedCacheEntry<T> {
  final T value;
  final DateTime expiresAt;

  _FeedCacheEntry(this.value, Duration ttl)
      : expiresAt = DateTime.now().add(ttl);
  bool get isValid => DateTime.now().isBefore(expiresAt);
}

/// Handles Dashboard/Browse feed aggregation, search, and cross-source matching.
class FeedService {
  FeedService._() {
    PrivacyService.instance.registerCacheHooks(
      onClearAll: _listCache.clear,
      onClearSource: (sourceId) =>
          _listCache.removeWhere((k, _) => k.startsWith('list:$sourceId:')),
    );
  }
  static final FeedService instance = FeedService._();

  final Map<String, _FeedCacheEntry<List<MangaSummary>>> _listCache = {};

  void clearListCache() {
    _listCache.clear();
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
        _listCache[key] = _FeedCacheEntry(items, const Duration(minutes: 5));
        return MangaListResult(items: items, warnings: const []);
      } catch (e) {
        registry.breaker.recordFailure(source, e.toString());
        AppLogger.instance.warn('SCRAPER', '$source failed: $e');
        return MangaListResult(items: const [], warnings: ['$source: $e']);
      }
    }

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
          _listCache[key] = _FeedCacheEntry(items, const Duration(minutes: 5));
          perSource[idx] = items;
        } catch (e) {
          registry.breaker.recordFailure(id, e.toString());
          AppLogger.instance.warn('SCRAPER', '$id failed: $e');
          warnings.add('$id: $e');
        }
      }),
    );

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

  /// Searches all enabled sources for a specific comic title.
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
}
