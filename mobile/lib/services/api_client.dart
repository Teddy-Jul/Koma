import 'package:flutter/foundation.dart';

import '../engine/manga_source.dart';
import '../models/manga.dart';
import 'app_logger.dart';
import 'feed_service.dart';
import 'privacy_service.dart';
import 'reader_service.dart';
import 'source_catalog_service.dart';

export 'feed_service.dart' show MangaListResult;
export 'reader_service.dart' show SimilarSeriesItem;

/// Thin facade delegating to feature-specific services while keeping
/// existing screen callers compatible.
class ApiClient {
  ApiClient._();
  static final ApiClient instance = ApiClient._();

  ValueNotifier<int> get sourcesRevision =>
      SourceCatalogService.instance.sourcesRevision;
  final ValueNotifier<int> langsRevision = ValueNotifier<int>(0);
  final ValueNotifier<int> nsfwRevision = ValueNotifier<int>(0);

  Future<void> init() async {
    await SourceRegistry.instance.init();
    AppLogger.instance.info('ENGINE', 'App initialized');
  }

  Map<String, String> imageHeadersFor(String sourceId) {
    return SourceRegistry.instance.get(sourceId)?.imageHeaders ??
        const {'User-Agent': 'KomaReader/1.0'};
  }

  void clearCacheForSource(String sourceId) =>
      PrivacyService.instance.clearSourceCaches(sourceId);

  void clearListCache() => FeedService.instance.clearListCache();

  Future<void> clearAllCookies() => PrivacyService.instance.clearAllCookies();

  Future<void> clearCookiesForSources(Set<String> sourceIds) =>
      PrivacyService.instance.clearCookiesForSources(sourceIds);

  Future<List<SourceStatusInfo>> getSources() =>
      SourceCatalogService.instance.getSources();

  Future<void> addCustomUrl({
    required String url,
    String? name,
    List<String>? langs,
  }) =>
      SourceCatalogService.instance.addCustomUrl(
        url: url,
        name: name,
        langs: langs,
      );

  Future<void> updateCustomUrl({
    required String existingId,
    required String url,
    required String name,
    List<String>? langs,
  }) =>
      SourceCatalogService.instance.updateCustomUrl(
        existingId: existingId,
        url: url,
        name: name,
        langs: langs,
      );

  Future<void> removeSource(String id) =>
      SourceCatalogService.instance.removeSource(id);

  Future<MangaListResult> getMangaList({
    String source = 'all',
    String query = '',
    int page = 1,
    List<String> langs = const ['id', 'en'],
    Set<String>? allowedSources,
    bool compare = true,
  }) =>
      FeedService.instance.getMangaList(
        source: source,
        query: query,
        page: page,
        langs: langs,
        allowedSources: allowedSources,
        compare: compare,
      );

  Future<List<SourceMatch>> findCrossSourceMatches({
    required String title,
    required List<String> langs,
  }) =>
      FeedService.instance.findCrossSourceMatches(title: title, langs: langs);

  Future<MangaDetail> getMangaDetail({
    required String sourceId,
    required String mangaId,
    List<String> langs = const ['id', 'en'],
    void Function(MangaDetail partial)? onChaptersUpdated,
    bool forceRefresh = false,
  }) =>
      ReaderService.instance.getMangaDetail(
        sourceId: sourceId,
        mangaId: mangaId,
        langs: langs,
        onChaptersUpdated: onChaptersUpdated,
        forceRefresh: forceRefresh,
      );

  Future<ChapterPages> getChapterPages({
    required String sourceId,
    required String chapterId,
    String? mangaId,
  }) =>
      ReaderService.instance.getChapterPages(
        sourceId: sourceId,
        chapterId: chapterId,
        mangaId: mangaId,
      );

  Future<List<SimilarSeriesItem>> fetchSimilarSeries({
    required String title,
    List<String> genres = const [],
    bool hideNsfw = false,
  }) =>
      ReaderService.instance.fetchSimilarSeries(
        title: title,
        genres: genres,
        hideNsfw: hideNsfw,
      );

  Future<List<MangaSummary>> findSimilarInInstalledSources({
    required String title,
    String? preferredSourceId,
    List<String> genres = const [],
    List<String> langs = const ['id', 'en'],
    bool hideNsfw = false,
    bool deduplicateTitles = true,
  }) =>
      ReaderService.instance.findSimilarInInstalledSources(
        title: title,
        preferredSourceId: preferredSourceId,
        genres: genres,
        langs: langs,
        hideNsfw: hideNsfw,
        deduplicateTitles: deduplicateTitles,
      );
}
