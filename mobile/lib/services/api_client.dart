import '../engine/compare.dart';
import '../engine/custom_source.dart';
import '../engine/manga_source.dart';
import '../models/manga.dart';
import 'app_logger.dart';

class CatalogSourceItem {
  final String id;
  final String name;
  final String baseUrl;
  final List<String> langs;
  final String description;
  final bool installed;

  const CatalogSourceItem({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.langs,
    required this.description,
    required this.installed,
  });
}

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

  final Map<String, _CacheEntry<List<MangaSummary>>> _listCache = {};
  final Map<String, _CacheEntry<MangaDetail>> _detailCache = {};
  final Map<String, _CacheEntry<ChapterPages>> _pagesCache = {};

  Future<void> init() async {
    await SourceRegistry.instance.init();
    AppLogger.instance.info('ENGINE', 'Standalone mobile engine initialized');
  }

  Map<String, String> imageHeadersFor(String sourceId) {
    return SourceRegistry.instance.get(sourceId)?.imageHeaders ??
        const {'User-Agent': 'KomaReader/1.0'};
  }

  Future<List<SourceStatusInfo>> getSources() async {
    await SourceRegistry.instance.init();
    return SourceRegistry.instance.listInfos();
  }

  Future<List<CatalogSourceItem>> getCatalog() async {
    await SourceRegistry.instance.init();
    return SourceRegistry.instance
        .getCatalog()
        .map(
          (cfg) => CatalogSourceItem(
            id: cfg.id,
            name: cfg.name,
            baseUrl: cfg.baseUrl,
            langs: cfg.langs,
            description: cfg.description,
            installed: SourceRegistry.instance.isInstalled(cfg.id),
          ),
        )
        .toList();
  }

  Future<void> installCatalogSource(String id) async {
    final cfg = SourceRegistry.instance.getCatalog().firstWhere(
          (c) => c.id == id,
          orElse: () => throw Exception('Catalog source not found: $id'),
        );
    await SourceRegistry.instance.installCustom(cfg);
    AppLogger.instance.info('SOURCES', 'Installed source: ${cfg.name}');
  }

  Future<void> addCustomUrl({
    required String url,
    String? name,
    List<String>? langs,
  }) async {
    final cfg = await buildCustomConfigFromUrl(
      rawUrl: url,
      name: name,
      langs: langs ?? const ['id', 'en'],
    );
    await SourceRegistry.instance.installCustom(cfg);
    AppLogger.instance.info(
      'SOURCES',
      'Added custom site: ${cfg.name} (${cfg.preset.name})',
    );
  }

  Future<void> removeSource(String id) async {
    final removed = await SourceRegistry.instance.removeCustom(id);
    if (!removed) {
      throw Exception('Built-in sources cannot be removed');
    }
    AppLogger.instance.info('SOURCES', 'Removed source: $id');
  }

  Future<MangaListResult> getMangaList({
    String source = 'all',
    String query = '',
    int page = 1,
    List<String> langs = const ['id', 'en'],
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
        final items = trimmed.isEmpty
            ? await src.getLatest(page, langs)
            : await src.search(trimmed, page, langs);
        registry.breaker.recordSuccess(source);
        _listCache[key] = _CacheEntry(items, const Duration(minutes: 5));
        return MangaListResult(items: items, warnings: const []);
      } catch (e) {
        registry.breaker.recordFailure(source, e.toString());
        AppLogger.instance.warn('SCRAPER', '$source failed: $e');
        return MangaListResult(items: const [], warnings: ['$source: $e']);
      }
    }

    // Combined mode across all enabled sources matching the user's languages
    final sources = registry.enabledForLangs(langs);
    final allItems = <MangaSummary>[];
    final warnings = <String>[];

    await Future.wait(
      sources.map((src) async {
        final id = src.info.id;
        final paused = registry.breaker.isTripped(id);
        if (paused != null) {
          warnings.add('$id: Paused ($paused)');
          return;
        }
        final key = 'list:$id:$trimmed:$page:${langs.join(',')}';
        final cached = _listCache[key];
        if (cached != null && cached.isValid) {
          allItems.addAll(cached.value);
          return;
        }
        try {
          final items = trimmed.isEmpty
              ? await src.getLatest(page, langs)
              : await src.search(trimmed, page, langs);
          registry.breaker.recordSuccess(id);
          _listCache[key] = _CacheEntry(items, const Duration(minutes: 5));
          allItems.addAll(items);
        } catch (e) {
          registry.breaker.recordFailure(id, e.toString());
          AppLogger.instance.warn('SCRAPER', '$id failed: $e');
          warnings.add('$id: $e');
        }
      }),
    );

    final finalItems = compare ? mergeAndCompare(allItems) : allItems;
    return MangaListResult(items: finalItems, warnings: warnings);
  }

  Future<MangaDetail> getMangaDetail({
    required String sourceId,
    required String mangaId,
    List<String> langs = const ['id', 'en'],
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
    final cached = _detailCache[key];
    if (cached != null && cached.isValid) return cached.value;

    try {
      final detail = await src.getMangaDetails(mangaId, langs);
      registry.breaker.recordSuccess(sourceId);
      _detailCache[key] = _CacheEntry(detail, const Duration(minutes: 10));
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
