import 'dart:convert';
import 'package:http/http.dart' as http;

import '../models/manga.dart';
import 'app_logger.dart';
import 'local_db.dart';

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

  factory CatalogSourceItem.fromJson(Map<String, dynamic> json) {
    return CatalogSourceItem(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      baseUrl: json['base_url'] as String? ?? '',
      langs: (json['langs'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList(),
      description: json['description'] as String? ?? '',
      installed: json['installed'] as bool? ?? false,
    );
  }
}

class MangaListResult {
  final List<MangaSummary> items;
  final List<String> warnings;

  const MangaListResult({required this.items, required this.warnings});
}

class ApiClient {
  ApiClient._();
  static final ApiClient instance = ApiClient._();

  static const Duration _timeout = Duration(seconds: 15);
  String _baseUrl = 'http://10.0.2.2:3001';

  String get baseUrl => _baseUrl;

  Future<void> init() async {
    _baseUrl = await LocalDb.instance.getSetting('backend_url', _baseUrl);
    AppLogger.instance.info('API', 'Initialized backend URL: $_baseUrl');
  }

  Future<void> setBaseUrl(String url) async {
    final cleaned = url.trim().replaceAll(RegExp(r'/+$'), '');
    _baseUrl = cleaned;
    await LocalDb.instance.setSetting('backend_url', cleaned);
    AppLogger.instance.info('API', 'Updated backend URL: $cleaned');
  }

  String proxyImageUrl(String rawUrl, String sourceId) {
    if (rawUrl.isEmpty) return '';
    return '$_baseUrl/api/proxy/image?url=${Uri.encodeComponent(rawUrl)}&source=${Uri.encodeComponent(sourceId)}';
  }

  Future<List<SourceStatusInfo>> getSources() async {
    try {
      final res = await http
          .get(Uri.parse('$_baseUrl/api/sources'))
          .timeout(_timeout);
      if (res.statusCode != 200) {
        throw Exception('HTTP ${res.statusCode}');
      }
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      return (data['sources'] as List<dynamic>? ?? [])
          .map((e) => SourceStatusInfo.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      AppLogger.instance.error('API', 'Failed to load sources', e);
      rethrow;
    }
  }

  Future<List<CatalogSourceItem>> getCatalog() async {
    try {
      final res = await http
          .get(Uri.parse('$_baseUrl/api/sources/catalog'))
          .timeout(_timeout);
      if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      return (data['catalog'] as List<dynamic>? ?? [])
          .map((e) => CatalogSourceItem.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      AppLogger.instance.error('API', 'Failed to load source catalog', e);
      rethrow;
    }
  }

  Future<void> installCatalogSource(String id) async {
    final res = await http
        .post(
          Uri.parse('$_baseUrl/api/sources/install'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'id': id}),
        )
        .timeout(_timeout);
    if (res.statusCode != 200) {
      AppLogger.instance.error('API', 'Install source $id failed: ${res.body}');
      throw Exception('Install failed (${res.statusCode})');
    }
    AppLogger.instance.info('SOURCES', 'Installed source: $id');
  }

  Future<void> addCustomUrl({
    required String url,
    String? name,
    List<String>? langs,
  }) async {
    final res = await http
        .post(
          Uri.parse('$_baseUrl/api/sources/custom'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'url': url,
            if (name != null && name.isNotEmpty) 'name': name,
            if (langs != null && langs.isNotEmpty) 'langs': langs,
          }),
        )
        .timeout(_timeout);
    if (res.statusCode != 200) {
      AppLogger.instance.error('API', 'Add custom URL failed: ${res.body}');
      throw Exception(res.body.isNotEmpty ? res.body : 'HTTP ${res.statusCode}');
    }
    AppLogger.instance.info('SOURCES', 'Added custom site: $url');
  }

  Future<void> removeSource(String id) async {
    final res = await http
        .delete(Uri.parse('$_baseUrl/api/sources/${Uri.encodeComponent(id)}'))
        .timeout(_timeout);
    if (res.statusCode != 204 && res.statusCode != 200) {
      throw Exception('Remove failed (${res.statusCode})');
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
    final uri = Uri.parse('$_baseUrl/api/manga').replace(queryParameters: {
      'source': source,
      if (query.trim().isNotEmpty) 'q': query.trim(),
      'page': page.toString(),
      if (langs.isNotEmpty) 'langs': langs.join(','),
      'compare': compare.toString(),
    });

    try {
      final res = await http.get(uri).timeout(_timeout);
      if (res.statusCode != 200) {
        throw Exception('HTTP ${res.statusCode}');
      }
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final items = (data['items'] as List<dynamic>? ?? [])
          .map((e) => MangaSummary.fromJson(e as Map<String, dynamic>))
          .toList();
      final warnings = (data['errors'] as List<dynamic>? ?? []).map((e) {
        final m = e as Map<String, dynamic>;
        final msg = '${m['source_id']}: ${m['message']}';
        AppLogger.instance.warn('SCRAPER', msg);
        return msg;
      }).toList();

      return MangaListResult(items: items, warnings: warnings);
    } catch (e) {
      AppLogger.instance.error('API', 'getMangaList failed ($source)', e);
      rethrow;
    }
  }

  Future<MangaDetail> getMangaDetail({
    required String sourceId,
    required String mangaId,
    List<String> langs = const ['id', 'en'],
  }) async {
    final uri = Uri.parse(
      '$_baseUrl/api/manga/${Uri.encodeComponent(sourceId)}/${Uri.encodeComponent(mangaId)}',
    ).replace(queryParameters: {
      if (langs.isNotEmpty) 'langs': langs.join(','),
    });

    try {
      final res = await http.get(uri).timeout(_timeout);
      if (res.statusCode != 200) {
        throw Exception('HTTP ${res.statusCode}: ${res.body}');
      }
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      return MangaDetail.fromJson(data['manga'] as Map<String, dynamic>);
    } catch (e) {
      AppLogger.instance.error('API', 'getMangaDetail failed ($sourceId/$mangaId)', e);
      rethrow;
    }
  }

  Future<ChapterPages> getChapterPages({
    required String sourceId,
    required String chapterId,
    String? mangaId,
  }) async {
    final uri = Uri.parse(
      '$_baseUrl/api/chapter/${Uri.encodeComponent(sourceId)}/${Uri.encodeComponent(chapterId)}',
    ).replace(queryParameters: {
      if (mangaId != null && mangaId.isNotEmpty) 'manga_id': mangaId,
    });

    try {
      final res = await http.get(uri).timeout(_timeout);
      if (res.statusCode != 200) {
        throw Exception('HTTP ${res.statusCode}: ${res.body}');
      }
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      return ChapterPages.fromJson(data['chapter'] as Map<String, dynamic>);
    } catch (e) {
      AppLogger.instance.error('API', 'getChapterPages failed ($sourceId/$chapterId)', e);
      rethrow;
    }
  }
}
