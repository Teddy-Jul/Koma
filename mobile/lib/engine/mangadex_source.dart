import 'dart:convert';

import '../models/manga.dart';
import 'compare.dart';
import 'http_client.dart';
import 'manga_source.dart';

class MangaDexSource extends MangaSource {
  static const String _apiBase = 'https://api.mangadex.org';
  static const String _coverBase = 'https://uploads.mangadex.org/covers';
  static const int _pageSize = 24;
  static const Duration _timeout = Duration(seconds: 15);

  @override
  SourceStatusInfo get info => const SourceStatusInfo(
        id: 'mangadex',
        name: 'MangaDex',
        baseUrl: 'https://mangadex.org',
        langs: ['en', 'id'],
        description: 'Official MangaDex REST API (EN & ID chapters)',
        enabled: true,
      );

  @override
  Map<String, String> get imageHeaders => const {
        'Referer': 'https://mangadex.org/',
        'User-Agent': 'KomaReader/1.0',
      };

  String _pickLocalized(Map<String, dynamic>? map, [String fallback = '']) {
    if (map == null || map.isEmpty) return fallback;
    return (map['en'] ??
            map['id'] ??
            map['ja-ro'] ??
            map['ja'] ??
            map.values.first)
        ?.toString() ??
        fallback;
  }

  String _mapType(String? origLang) {
    switch (origLang) {
      case 'ko':
        return 'Manhwa';
      case 'zh':
      case 'zh-hk':
        return 'Manhua';
      case 'ja':
        return 'Manga';
      default:
        return 'Unknown';
    }
  }

  String _extractCover(Map<String, dynamic> manga, String size) {
    final id = manga['id'] as String? ?? '';
    final rels = manga['relationships'] as List<dynamic>? ?? [];
    for (final rel in rels) {
      final r = rel as Map<String, dynamic>;
      if (r['type'] == 'cover_art') {
        final attrs = r['attributes'] as Map<String, dynamic>?;
        final fileName = attrs?['fileName'] as String?;
        if (fileName != null && fileName.isNotEmpty) {
          return '$_coverBase/$id/$fileName.$size.jpg';
        }
      }
    }
    return '';
  }

  MangaSummary _toSummary(
    Map<String, dynamic> manga, [
    Map<String, String> chapterMap = const {},
  ]) {
    final attrs = manga['attributes'] as Map<String, dynamic>? ?? {};
    final latestChId = attrs['latestUploadedChapter'] as String?;
    final resolvedCh = (latestChId != null && chapterMap.containsKey(latestChId))
        ? chapterMap[latestChId]
        : null;
    final rawLastCh = attrs['lastChapter'] as String?;
    final chNumStr = (resolvedCh != null && resolvedCh.isNotEmpty)
        ? resolvedCh
        : ((rawLastCh != null && rawLastCh.isNotEmpty) ? rawLastCh : null);
    final latestChapter = chNumStr != null ? 'Ch. $chNumStr' : null;

    final altTitles = <String>[];
    for (final entry in (attrs['altTitles'] as List<dynamic>? ?? [])) {
      if (entry is Map) {
        for (final v in entry.values) {
          final s = v?.toString().trim() ?? '';
          if (s.isNotEmpty) altTitles.add(s);
        }
      }
    }

    final genres = (attrs['tags'] as List<dynamic>? ?? [])
        .map((t) => _pickLocalized(
              ((t as Map<String, dynamic>)['attributes']
                      as Map<String, dynamic>?)?['name']
                  as Map<String, dynamic>?,
            ))
        .where((g) => g.isNotEmpty)
        .toList();

    return MangaSummary(
      id: manga['id'] as String? ?? '',
      sourceId: 'mangadex',
      sourceName: 'MangaDex',
      title: _pickLocalized(attrs['title'] as Map<String, dynamic>?, 'Untitled'),
      coverUrl: _extractCover(manga, '256'),
      latestChapter: latestChapter,
      chapterNumber: parseChapterNumber(chNumStr),
      mangaType: _mapType(attrs['originalLanguage'] as String?),
      status: attrs['status'] as String?,
      langs: const ['en', 'id'],
      genres: genres,
      altTitles: altTitles,
    );
  }

  String _buildQuery(Map<String, dynamic> params) {
    final parts = <String>[];
    params.forEach((k, v) {
      if (v is List) {
        for (final item in v) {
          parts.add('${Uri.encodeQueryComponent(k)}=${Uri.encodeQueryComponent(item.toString())}');
        }
      } else {
        parts.add('${Uri.encodeQueryComponent(k)}=${Uri.encodeQueryComponent(v.toString())}');
      }
    });
    return parts.join('&');
  }

  Future<Map<String, String>> _fetchLatestChapterNumbers(
    List<dynamic> rawList,
  ) async {
    final ids = <String>{};
    for (final entry in rawList) {
      if (entry is! Map<String, dynamic>) continue;
      final attrs = entry['attributes'] as Map<String, dynamic>?;
      final chId = attrs?['latestUploadedChapter'] as String?;
      if (chId != null && chId.isNotEmpty) {
        ids.add(chId);
      }
    }
    if (ids.isEmpty) return const {};

    try {
      final qs = _buildQuery({
        'limit': 100,
        'ids[]': ids.take(100).toList(),
      });
      final res = await AppHttpClient.instance.client
          .get(Uri.parse('$_apiBase/chapter?$qs'), headers: imageHeaders)
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return const {};
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final out = <String, String>{};
      for (final ch in (data['data'] as List<dynamic>? ?? [])) {
        if (ch is! Map<String, dynamic>) continue;
        final id = ch['id'] as String? ?? '';
        final attrs = ch['attributes'] as Map<String, dynamic>?;
        final numStr = attrs?['chapter'] as String?;
        if (id.isNotEmpty && numStr != null && numStr.isNotEmpty) {
          out[id] = numStr;
        }
      }
      return out;
    } catch (_) {
      return const {};
    }
  }

  @override
  Future<List<MangaSummary>> getLatest(int page, List<String> langs) async {
    final offset = (page - 1).clamp(0, 1000) * _pageSize;
    final qs = _buildQuery({
      'limit': _pageSize,
      'offset': offset,
      'order[latestUploadedChapter]': 'desc',
      'includes[]': ['cover_art'],
      'contentRating[]': ['safe', 'suggestive'],
      if (langs.isNotEmpty) 'availableTranslatedLanguage[]': langs,
    });
    final res = await AppHttpClient.instance.client
        .get(Uri.parse('$_apiBase/manga?$qs'), headers: imageHeaders)
        .timeout(_timeout);
    if (res.statusCode != 200) {
      throw Exception('MangaDex HTTP ${res.statusCode}');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final rawList = data['data'] as List<dynamic>? ?? [];
    final chapterMap = await _fetchLatestChapterNumbers(rawList);
    return rawList
        .map((e) => _toSummary(e as Map<String, dynamic>, chapterMap))
        .toList();
  }

  @override
  Future<List<MangaSummary>> search(
    String query,
    int page,
    List<String> langs,
  ) async {
    final offset = (page - 1).clamp(0, 1000) * _pageSize;
    final qs = _buildQuery({
      'title': query,
      'limit': _pageSize,
      'offset': offset,
      'order[relevance]': 'desc',
      'includes[]': ['cover_art'],
      'contentRating[]': ['safe', 'suggestive'],
      if (langs.isNotEmpty) 'availableTranslatedLanguage[]': langs,
    });
    final res = await AppHttpClient.instance.client
        .get(Uri.parse('$_apiBase/manga?$qs'), headers: imageHeaders)
        .timeout(_timeout);
    if (res.statusCode != 200) {
      throw Exception('MangaDex HTTP ${res.statusCode}');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final rawList = data['data'] as List<dynamic>? ?? [];
    final chapterMap = await _fetchLatestChapterNumbers(rawList);
    return rawList
        .map((e) => _toSummary(e as Map<String, dynamic>, chapterMap))
        .toList();
  }

  @override
  Future<MangaDetail> getMangaDetails(String mangaId, List<String> langs) async {
    final activeLangs = langs.isEmpty ? ['en', 'id'] : langs;
    final mangaQs = _buildQuery({
      'includes[]': ['cover_art', 'author', 'artist'],
    });
    final feedQs = _buildQuery({
      'limit': 100,
      'order[chapter]': 'desc',
      'contentRating[]': ['safe', 'suggestive'],
      'translatedLanguage[]': activeLangs,
    });

    final results = await Future.wait([
      AppHttpClient.instance.client
          .get(Uri.parse('$_apiBase/manga/$mangaId?$mangaQs'), headers: imageHeaders)
          .timeout(_timeout),
      AppHttpClient.instance.client
          .get(Uri.parse('$_apiBase/manga/$mangaId/feed?$feedQs'), headers: imageHeaders)
          .timeout(_timeout),
    ]);

    if (results[0].statusCode != 200) {
      throw Exception('MangaDex manga HTTP ${results[0].statusCode}');
    }
    if (results[1].statusCode != 200) {
      throw Exception('MangaDex feed HTTP ${results[1].statusCode}');
    }

    final manga =
        (jsonDecode(results[0].body) as Map<String, dynamic>)['data'] as Map<String, dynamic>;
    final feed =
        (jsonDecode(results[1].body) as Map<String, dynamic>)['data'] as List<dynamic>? ?? [];

    final attrs = manga['attributes'] as Map<String, dynamic>? ?? {};
    final rels = manga['relationships'] as List<dynamic>? ?? [];
    String? author;
    for (final rel in rels) {
      final r = rel as Map<String, dynamic>;
      if (r['type'] == 'author') {
        author = (r['attributes'] as Map<String, dynamic>?)?['name'] as String?;
        break;
      }
    }

    final genres = (attrs['tags'] as List<dynamic>? ?? [])
        .map((t) => _pickLocalized(
              ((t as Map<String, dynamic>)['attributes'] as Map<String, dynamic>?)?['name']
                  as Map<String, dynamic>?,
            ))
        .where((g) => g.isNotEmpty)
        .toList();

    final seen = <String>{};
    final chapters = <ChapterSummary>[];
    for (final item in feed) {
      final ch = item as Map<String, dynamic>;
      final cAttrs = ch['attributes'] as Map<String, dynamic>? ?? {};
      if ((cAttrs['pages'] as int? ?? 0) == 0) continue;
      final num = (cAttrs['chapter'] as String?) ?? '0';
      final lang = (cAttrs['translatedLanguage'] as String?) ?? 'en';
      if (!seen.add('$num-$lang')) continue;
      final pub = cAttrs['publishAt'] as String?;
      chapters.add(
        ChapterSummary(
          id: ch['id'] as String? ?? '',
          number: num,
          title: cAttrs['title'] as String?,
          releasedAt: pub != null && pub.length >= 10 ? pub.substring(0, 10) : null,
          lang: lang,
        ),
      );
    }

    return MangaDetail(
      id: manga['id'] as String? ?? mangaId,
      sourceId: 'mangadex',
      sourceName: 'MangaDex',
      title: _pickLocalized(attrs['title'] as Map<String, dynamic>?, 'Untitled'),
      coverUrl: _extractCover(manga, '512'),
      mangaType: _mapType(attrs['originalLanguage'] as String?),
      status: attrs['status'] as String?,
      author: author,
      description: _pickLocalized(
        attrs['description'] as Map<String, dynamic>?,
        'No synopsis available.',
      ),
      genres: genres,
      chapters: chapters,
    );
  }

  @override
  Future<ChapterPages> getChapterPages(String chapterId, {String? mangaId}) async {
    final results = await Future.wait([
      AppHttpClient.instance.client
          .get(Uri.parse('$_apiBase/at-home/server/$chapterId'), headers: imageHeaders)
          .timeout(_timeout),
      AppHttpClient.instance.client
          .get(Uri.parse('$_apiBase/chapter/$chapterId'), headers: imageHeaders)
          .timeout(_timeout),
    ]);

    if (results[0].statusCode != 200) {
      throw Exception('MangaDex at-home HTTP ${results[0].statusCode}');
    }
    final atHome = jsonDecode(results[0].body) as Map<String, dynamic>;
    final baseUrl = atHome['baseUrl'] as String;
    final chData = atHome['chapter'] as Map<String, dynamic>;
    final hash = chData['hash'] as String;
    final files = (chData['data'] as List<dynamic>? ?? []).map((e) => e.toString());
    final pages = files.map((f) => '$baseUrl/data/$hash/$f').toList();

    String title = 'Chapter';
    String resolvedMangaId = mangaId ?? '';
    if (results[1].statusCode == 200) {
      final meta = (jsonDecode(results[1].body) as Map<String, dynamic>)['data']
          as Map<String, dynamic>;
      final attrs = meta['attributes'] as Map<String, dynamic>? ?? {};
      final num = attrs['chapter'] as String? ?? '';
      final chTitle = attrs['title'] as String? ?? '';
      if (num.isNotEmpty && chTitle.isNotEmpty) {
        title = 'Chapter $num - $chTitle';
      } else if (num.isNotEmpty) {
        title = 'Chapter $num';
      } else if (chTitle.isNotEmpty) {
        title = chTitle;
      }
      if (resolvedMangaId.isEmpty) {
        final rels = meta['relationships'] as List<dynamic>? ?? [];
        for (final rel in rels) {
          final r = rel as Map<String, dynamic>;
          if (r['type'] == 'manga') {
            resolvedMangaId = r['id'] as String? ?? '';
            break;
          }
        }
      }
    }

    return ChapterPages(
      chapterId: chapterId,
      mangaId: resolvedMangaId,
      sourceId: 'mangadex',
      title: title,
      pages: pages,
    );
  }
}
