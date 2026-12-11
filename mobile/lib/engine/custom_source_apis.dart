part of 'custom_source.dart';

const int _mdPageSize = 24;

extension _CustomSourceApis on CustomSiteSource {

  String _mdPickLocalized(Map<String, dynamic>? map, [String fallback = '']) {
    if (map == null || map.isEmpty) return fallback;
    return (map['en'] ??
                map['id'] ??
                map['ja-ro'] ??
                map['ja'] ??
                map.values.first)
            ?.toString() ??
        fallback;
  }

  String _mdMapType(String? origLang) {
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

  String _mdExtractCover(Map<String, dynamic> manga, String size) {
    final id = manga['id'] as String? ?? '';
    final rels = manga['relationships'] as List<dynamic>? ?? [];
    for (final rel in rels) {
      final r = rel as Map<String, dynamic>;
      if (r['type'] == 'cover_art') {
        final attrs = r['attributes'] as Map<String, dynamic>?;
        final fileName = attrs?['fileName'] as String?;
        if (fileName != null && fileName.isNotEmpty) {
          return '$_mdCoverBase/$id/$fileName.$size.jpg';
        }
      }
    }
    return '';
  }

  String _mdBuildQuery(Map<String, dynamic> params) {
    final parts = <String>[];
    params.forEach((k, v) {
      if (v is List) {
        for (final item in v) {
          parts.add(
            '${Uri.encodeQueryComponent(k)}=${Uri.encodeQueryComponent(item.toString())}',
          );
        }
      } else {
        parts.add(
          '${Uri.encodeQueryComponent(k)}=${Uri.encodeQueryComponent(v.toString())}',
        );
      }
    });
    return parts.join('&');
  }

  Future<Map<String, String>> _mdFetchLatestChapterNumbers(
    List<dynamic> rawList,
  ) async {
    final ids = <String>{};
    for (final entry in rawList) {
      if (entry is! Map<String, dynamic>) continue;
      final attrs = entry['attributes'] as Map<String, dynamic>?;
      final chId = attrs?['latestUploadedChapter'] as String?;
      if (chId != null && chId.isNotEmpty) ids.add(chId);
    }
    if (ids.isEmpty) return const {};
    try {
      final qs = _mdBuildQuery({'limit': 100, 'ids[]': ids.take(100).toList()});
      final uri = SecurityGuard.validateExternalUrl('$_mdApiBase/chapter?$qs');
      final res = await AppHttpClient.instance.client
          .get(uri, headers: imageHeaders)
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return const {};
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final out = <String, String>{};
      for (final ch in (data['data'] as List<dynamic>? ?? [])) {
        if (ch is! Map<String, dynamic>) continue;
        final id = ch['id'] as String? ?? '';
        final numStr = (ch['attributes'] as Map<String, dynamic>?)?['chapter']
            as String?;
        if (id.isNotEmpty && numStr != null && numStr.isNotEmpty) {
          out[id] = numStr;
        }
      }
      return out;
    } catch (_) {
      return const {};
    }
  }

  MangaSummary _mdToSummary(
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
        .map((t) => _mdPickLocalized(
              ((t as Map<String, dynamic>)['attributes']
                      as Map<String, dynamic>?)?['name']
                  as Map<String, dynamic>?,
            ))
        .where((g) => g.isNotEmpty)
        .toList();
    return MangaSummary(
      id: manga['id'] as String? ?? '',
      sourceId: config.id,
      sourceName: config.name,
      title: _mdPickLocalized(attrs['title'] as Map<String, dynamic>?, 'Untitled'),
      coverUrl: _mdExtractCover(manga, '256'),
      latestChapter: chNumStr != null ? 'Ch. $chNumStr' : null,
      chapterNumber: parseChapterNumber(chNumStr),
      mangaType: _mdMapType(attrs['originalLanguage'] as String?),
      status: attrs['status'] as String?,
      langs: config.langs,
      genres: genres,
      altTitles: altTitles,
      updatedAt: parseUpdatedAt(
        attrs['latestUploadedAt'] ?? attrs['updatedAt'] ?? attrs['createdAt'],
      ),
    );
  }

  Future<List<MangaSummary>> _restApiGetLatest(
    int page,
    List<String> langs,
  ) async {
    final offset = (page - 1).clamp(0, 1000) * _mdPageSize;
    final orderKey = activeSort == 'Most Popular'
        ? 'order[followedCount]'
        : 'order[latestUploadedChapter]';
    final origLang = switch (activeType) {
      'Manga' => 'ja',
      'Manhwa' => 'ko',
      'Manhua' => 'zh',
      _ => null,
    };
    final qs = _mdBuildQuery({
      'limit': _mdPageSize,
      'offset': offset,
      orderKey: 'desc',
      'includes[]': ['cover_art'],
      'contentRating[]': ['safe', 'suggestive'],
      if (origLang != null) 'originalLanguage[]': [origLang],
      if (langs.isNotEmpty) 'availableTranslatedLanguage[]': langs,
    });
    final uri = SecurityGuard.validateExternalUrl('$_mdApiBase/manga?$qs');
    final res = await AppHttpClient.instance.client
        .get(uri, headers: imageHeaders)
        .timeout(CustomSiteSource._timeout);
    if (res.statusCode != 200) {
      throw Exception('${config.name} API HTTP ${res.statusCode}');
    }
    final rawList =
        (jsonDecode(res.body) as Map<String, dynamic>)['data'] as List<dynamic>? ??
            [];
    final chapterMap = await _mdFetchLatestChapterNumbers(rawList);
    return rawList
        .map((e) => _mdToSummary(e as Map<String, dynamic>, chapterMap))
        .toList();
  }

  Future<List<MangaSummary>> _restApiSearch(
    String query,
    int page,
    List<String> langs,
  ) async {
    final offset = (page - 1).clamp(0, 1000) * _mdPageSize;
    final qs = _mdBuildQuery({
      'title': query,
      'limit': _mdPageSize,
      'offset': offset,
      'order[relevance]': 'desc',
      'includes[]': ['cover_art'],
      'contentRating[]': ['safe', 'suggestive'],
      if (langs.isNotEmpty) 'availableTranslatedLanguage[]': langs,
    });
    final uri = SecurityGuard.validateExternalUrl('$_mdApiBase/manga?$qs');
    final res = await AppHttpClient.instance.client
        .get(uri, headers: imageHeaders)
        .timeout(CustomSiteSource._timeout);
    if (res.statusCode != 200) {
      throw Exception('${config.name} API HTTP ${res.statusCode}');
    }
    final rawList =
        (jsonDecode(res.body) as Map<String, dynamic>)['data'] as List<dynamic>? ??
            [];
    final chapterMap = await _mdFetchLatestChapterNumbers(rawList);
    return rawList
        .map((e) => _mdToSummary(e as Map<String, dynamic>, chapterMap))
        .toList();
  }

  Future<MangaDetail> _restApiGetDetails(
    String mangaId,
    List<String> langs,
  ) async {
    final activeLangs = langs.isEmpty ? ['en', 'id'] : langs;
    final mangaQs = _mdBuildQuery({
      'includes[]': ['cover_art', 'author', 'artist'],
    });
    final feedQs = _mdBuildQuery({
      'limit': 100,
      'order[chapter]': 'desc',
      'contentRating[]': ['safe', 'suggestive'],
      'translatedLanguage[]': activeLangs,
    });
    final mangaUri =
        SecurityGuard.validateExternalUrl('$_mdApiBase/manga/$mangaId?$mangaQs');
    final feedUri = SecurityGuard.validateExternalUrl(
        '$_mdApiBase/manga/$mangaId/feed?$feedQs');
    final results = await Future.wait([
      AppHttpClient.instance.client
          .get(mangaUri, headers: imageHeaders)
          .timeout(CustomSiteSource._timeout),
      AppHttpClient.instance.client
          .get(feedUri, headers: imageHeaders)
          .timeout(CustomSiteSource._timeout),
    ]);
    if (results[0].statusCode != 200) {
      throw Exception('${config.name} API manga HTTP ${results[0].statusCode}');
    }
    if (results[1].statusCode != 200) {
      throw Exception('${config.name} API feed HTTP ${results[1].statusCode}');
    }
    final manga = (jsonDecode(results[0].body) as Map<String, dynamic>)['data']
        as Map<String, dynamic>;
    final feed = (jsonDecode(results[1].body) as Map<String, dynamic>)['data']
            as List<dynamic>? ??
        [];
    final attrs = manga['attributes'] as Map<String, dynamic>? ?? {};
    String? author;
    for (final rel in (manga['relationships'] as List<dynamic>? ?? [])) {
      final r = rel as Map<String, dynamic>;
      if (r['type'] == 'author') {
        author = (r['attributes'] as Map<String, dynamic>?)?['name'] as String?;
        break;
      }
    }
    final genres = (attrs['tags'] as List<dynamic>? ?? [])
        .map((t) => _mdPickLocalized(
              ((t as Map<String, dynamic>)['attributes']
                      as Map<String, dynamic>?)?['name']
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
      sourceId: config.id,
      sourceName: config.name,
      title: _mdPickLocalized(attrs['title'] as Map<String, dynamic>?, 'Untitled'),
      coverUrl: _mdExtractCover(manga, '512'),
      mangaType: _mdMapType(attrs['originalLanguage'] as String?),
      status: attrs['status'] as String?,
      author: author,
      description: _mdPickLocalized(
        attrs['description'] as Map<String, dynamic>?,
        'No synopsis available.',
      ),
      genres: genres,
      chapters: chapters,
    );
  }

  Future<ChapterPages> _restApiGetChapterPages(
    String chapterId, {
    String? mangaId,
  }) async {
    final atHomeUri = SecurityGuard.validateExternalUrl(
        '$_mdApiBase/at-home/server/$chapterId');
    final chUri =
        SecurityGuard.validateExternalUrl('$_mdApiBase/chapter/$chapterId');
    final results = await Future.wait([
      AppHttpClient.instance.client
          .get(atHomeUri, headers: imageHeaders)
          .timeout(CustomSiteSource._timeout),
      AppHttpClient.instance.client
          .get(chUri, headers: imageHeaders)
          .timeout(CustomSiteSource._timeout),
    ]);
    if (results[0].statusCode != 200) {
      throw Exception('${config.name} API at-home HTTP ${results[0].statusCode}');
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
        for (final rel in (meta['relationships'] as List<dynamic>? ?? [])) {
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
      sourceId: config.id,
      title: title,
      pages: pages,
    );
  }

  Map<String, String> get _v1Headers => {
        'Origin': _base,
        'Referer': '$_base/',
        'User-Agent': CustomSiteSource._ua,
      };

  List<String> _v1TaxonomyNames(Map<String, dynamic>? taxonomy, String key) {
    final list = taxonomy?[key] as List<dynamic>? ?? [];
    return list
        .whereType<Map>()
        .map((e) => e['name']?.toString().trim() ?? '')
        .where((s) => s.isNotEmpty)
        .toList();
  }

  MangaSummary _v1ToSummary(Map<String, dynamic> item) {
    final taxonomy = item['taxonomy'] as Map<String, dynamic>?;
    final formats = _v1TaxonomyNames(taxonomy, 'Format');
    final genres = _v1TaxonomyNames(taxonomy, 'Genre');
    final chNum = (item['latest_chapter_number'] as num?)?.toDouble() ?? 0.0;
    final chLabel = chNum > 0
        ? 'Chapter ${chNum == chNum.roundToDouble() ? chNum.toInt() : chNum}'
        : null;
    final rawCover = (item['cover_portrait_url']?.toString().isNotEmpty == true)
        ? item['cover_portrait_url']?.toString()
        : item['cover_image_url']?.toString();
    final altRaw = item['alternative_title']?.toString() ?? '';
    final altTitles = altRaw
        .split(RegExp(r'[|,]'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .take(12)
        .toList();
    return MangaSummary(
      id: item['manga_id']?.toString() ?? '',
      sourceId: config.id,
      sourceName: config.name,
      title: item['title']?.toString().trim() ?? 'Untitled',
      coverUrl: _normalizeUrl(rawCover),
      latestChapter: chLabel,
      chapterNumber: chNum,
      mangaType: formats.isNotEmpty ? _inferMangaType(formats.first) : 'Unknown',
      langs: config.langs,
      genres: genres,
      altTitles: altTitles,
      updatedAt: parseUpdatedAt(
        item['latest_chapter_time'] ??
            item['updated_at'] ??
            item['created_at'],
      ),
    );
  }

  Future<List<MangaSummary>> _v1ListFetchPage(
    int apiPage, {
    String? query,
  }) async {
    final qPart = (query != null && query.isNotEmpty)
        ? '&q=${Uri.encodeQueryComponent(query)}'
        : '&sort=latest';
    final uri = SecurityGuard.validateExternalUrl(
      '$_v1ApiOrigin/manga/list?page=$apiPage&page_size=24$qPart',
    );
    final res = await AppHttpClient.instance.client
        .get(uri, headers: _v1Headers)
        .timeout(CustomSiteSource._timeout);
    if (res.statusCode != 200) {
      throw Exception('${config.name} API HTTP ${res.statusCode}');
    }
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    final list = decoded['data'] as List<dynamic>? ?? [];
    return list
        .whereType<Map<String, dynamic>>()
        .map(_v1ToSummary)
        .where((m) => m.id.isNotEmpty)
        .toList();
  }

  Future<List<MangaSummary>> _v1ListGetLatest(
    int page,
    List<String> langs,
  ) async {
    final p1 = (page - 1) * 2 + 1;
    final results = await Future.wait([
      _v1ListFetchPage(p1),
      _v1ListFetchPage(p1 + 1).catchError((_) => const <MangaSummary>[]),
    ]);
    final seen = <String>{};
    return [
      for (final list in results)
        for (final m in list)
          if (seen.add(m.id)) m,
    ];
  }

  Future<List<MangaSummary>> _v1ListSearch(
    String query,
    int page,
    List<String> langs,
  ) async {
    final p1 = (page - 1) * 2 + 1;
    final results = await Future.wait([
      _v1ListFetchPage(p1, query: query),
      _v1ListFetchPage(p1 + 1, query: query)
          .catchError((_) => const <MangaSummary>[]),
    ]);
    final seen = <String>{};
    return [
      for (final list in results)
        for (final m in list)
          if (seen.add(m.id)) m,
    ];
  }

  Future<MangaDetail> _v1ListGetDetails(
    String mangaId,
    List<String> langs,
  ) async {
    final detailUri = SecurityGuard.validateExternalUrl(
      '$_v1ApiOrigin/manga/detail/$mangaId',
    );
    final chUri = SecurityGuard.validateExternalUrl(
      '$_v1ApiOrigin/chapter/$mangaId/list?page=1&page_size=300',
    );
    final results = await Future.wait([
      AppHttpClient.instance.client
          .get(detailUri, headers: _v1Headers)
          .timeout(CustomSiteSource._timeout),
      AppHttpClient.instance.client
          .get(chUri, headers: _v1Headers)
          .timeout(CustomSiteSource._timeout),
    ]);
    if (results[0].statusCode != 200) {
      throw Exception('${config.name} API detail HTTP ${results[0].statusCode}');
    }
    final detailData =
        (jsonDecode(results[0].body) as Map<String, dynamic>)['data']
            as Map<String, dynamic>? ??
            {};
    final chList = results[1].statusCode == 200
        ? ((jsonDecode(results[1].body) as Map<String, dynamic>)['data']
                as List<dynamic>? ??
            [])
        : const [];

    final taxonomy = detailData['taxonomy'] as Map<String, dynamic>?;
    final formats = _v1TaxonomyNames(taxonomy, 'Format');
    final genres = _v1TaxonomyNames(taxonomy, 'Genre');
    final authors = _v1TaxonomyNames(taxonomy, 'Author');
    final rawCover =
        (detailData['cover_portrait_url']?.toString().isNotEmpty == true)
            ? detailData['cover_portrait_url']?.toString()
            : detailData['cover_image_url']?.toString();

    final chapters = <ChapterSummary>[];
    for (final item in chList.whereType<Map<String, dynamic>>()) {
      final chId = item['chapter_id']?.toString() ?? '';
      if (chId.isEmpty) continue;
      final chNum = (item['chapter_number'] as num?)?.toDouble() ?? 0.0;
      final numStr = chNum == chNum.roundToDouble()
          ? chNum.toInt().toString()
          : chNum.toString();
      final chTitle = item['chapter_title']?.toString().trim();
      final rel = item['release_date']?.toString() ?? '';
      chapters.add(
        ChapterSummary(
          id: chId,
          number: numStr,
          title: (chTitle != null && chTitle.isNotEmpty)
              ? chTitle
              : 'Chapter $numStr',
          releasedAt: rel.length >= 10 ? rel.substring(0, 10) : null,
          lang: config.langs.isNotEmpty ? config.langs.first : null,
        ),
      );
    }

    return MangaDetail(
      id: detailData['manga_id']?.toString() ?? mangaId,
      sourceId: config.id,
      sourceName: config.name,
      title: detailData['title']?.toString().trim() ?? mangaId,
      coverUrl: _normalizeUrl(rawCover),
      mangaType: formats.isNotEmpty ? _inferMangaType(formats.first) : 'Unknown',
      author: authors.isNotEmpty ? authors.first : null,
      description: detailData['description']?.toString().trim() ??
          'No synopsis available.',
      genres: genres,
      chapters: chapters,
    );
  }

  Future<ChapterPages> _v1ListGetChapterPages(
    String chapterId, {
    String? mangaId,
  }) async {
    final uri = SecurityGuard.validateExternalUrl(
      '$_v1ApiOrigin/chapter/detail/$chapterId',
    );
    final res = await AppHttpClient.instance.client
        .get(uri, headers: _v1Headers)
        .timeout(CustomSiteSource._timeout);
    if (res.statusCode != 200) {
      throw Exception('${config.name} API chapter HTTP ${res.statusCode}');
    }
    final data = (jsonDecode(res.body) as Map<String, dynamic>)['data']
            as Map<String, dynamic>? ??
        {};
    final baseUrl =
        (data['base_url']?.toString() ?? '').replaceAll(RegExp(r'/+$'), '');
    final chObj = data['chapter'] as Map<String, dynamic>? ?? {};
    final path = chObj['path']?.toString() ?? '';
    final files = (chObj['data'] as List<dynamic>? ?? []).map((e) => e.toString());
    final pages = files
        .map((f) => '$baseUrl$path$f')
        .where((u) => u.startsWith('http'))
        .toList();
    final chNum = (data['chapter_number'] as num?)?.toDouble() ?? 0.0;
    final numStr = chNum == chNum.roundToDouble()
        ? chNum.toInt().toString()
        : chNum.toString();
    return ChapterPages(
      chapterId: chapterId,
      mangaId: data['manga_id']?.toString() ?? mangaId ?? '',
      sourceId: config.id,
      title: chNum > 0 ? 'Chapter $numStr' : 'Chapter',
      pages: pages,
    );
  }

  String get _mangaBakaApiBase =>
      (config.selectors['apiBase'] ?? 'https://api.mangabaka.org')
          .replaceAll(RegExp(r'/+$'), '');

  MangaSummary _mapMangaBakaSeries(Map<String, dynamic> item) {
    final id = (item['id'] ?? '').toString();
    final canonical = (item['canonical_url'] ?? '').toString().trim();
    if (id.isNotEmpty && canonical.isNotEmpty) {
      _resolvedDetailUrls.putIfAbsent(id, () => canonical);
    }
    final cover = item['cover'] as Map<String, dynamic>?;
    final x250 = cover?['x250'] as Map<String, dynamic>?;
    final x350 = cover?['x350'] as Map<String, dynamic>?;
    final rawCover = cover?['raw'] as Map<String, dynamic>?;
    final coverUrl =
        (x250?['x2'] ?? x350?['x1'] ?? rawCover?['url'] ?? '').toString();
    final rawType = (item['type'] ?? '').toString().trim();
    final mangaType = rawType.isNotEmpty
        ? '${rawType[0].toUpperCase()}${rawType.substring(1).toLowerCase()}'
        : 'Manga';
    final totalCh =
        double.tryParse((item['total_chapters'] ?? '').toString()) ?? 0.0;
    final latestLabel = totalCh > 0
        ? 'Chapter ${totalCh == totalCh.roundToDouble() ? totalCh.toInt() : totalCh}'
        : null;
    final rating = (item['content_rating'] ?? '').toString().toLowerCase();
    final rawGenres = (item['genres'] as List<dynamic>? ?? [])
        .map((e) => e.toString().replaceAll('_', ' ').trim())
        .where((e) => e.isNotEmpty);
    final rawTags = (item['tags'] as List<dynamic>? ?? [])
        .take(12)
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty);
    final genres = <String>{
      ...rawGenres,
      ...rawTags,
      if (rating == 'erotica' || rating == 'pornographic' || rating == 'nsfw')
        'NSFW',
    }.toList();
    final altTitles = <String>[
      if ((item['romanized_title'] ?? '').toString().trim().isNotEmpty)
        item['romanized_title'].toString().trim(),
      if ((item['native_title'] ?? '').toString().trim().isNotEmpty)
        item['native_title'].toString().trim(),
    ];
    final rawSec = item['secondary_titles'];
    if (rawSec is List) {
      for (final e in rawSec.whereType<Map<String, dynamic>>()) {
        final t = (e['title'] ?? '').toString().trim();
        if (t.isNotEmpty) altTitles.add(t);
      }
    } else if (rawSec is Map) {
      for (final v in rawSec.values) {
        if (v is List) {
          for (final e in v.whereType<Map<String, dynamic>>()) {
            final t = (e['title'] ?? '').toString().trim();
            if (t.isNotEmpty) altTitles.add(t);
          }
        }
      }
    }

    return MangaSummary(
      id: id,
      sourceId: config.id,
      sourceName: config.name,
      title: (item['title'] ?? 'Untitled').toString(),
      coverUrl: coverUrl,
      latestChapter: latestLabel,
      chapterNumber: totalCh,
      mangaType: mangaType,
      langs: config.langs,
      altTitles: altTitles,
      genres: genres,
      updatedAt: parseUpdatedAt(
        item['updated_at'] ?? item['last_updated'] ?? item['created_at'],
      ),
    );
  }

  Future<List<MangaSummary>> _mangaBakaGetLatest(
    int page,
    List<String> langs,
  ) async {
    final uri = SecurityGuard.validateExternalUrl(
      '$_mangaBakaApiBase/v1/series/search?page=$page&limit=24',
    );
    final res = await AppHttpClient.instance.client
        .get(uri, headers: {'User-Agent': WebViewFetcher.sharedUserAgent})
        .timeout(CustomSiteSource._timeout);
    if (res.statusCode != 200) {
      throw Exception('${config.name} API HTTP ${res.statusCode}');
    }
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    final data = decoded['data'] as List<dynamic>? ?? [];
    return data
        .whereType<Map<String, dynamic>>()
        .map(_mapMangaBakaSeries)
        .toList();
  }

  Future<List<MangaSummary>> _mangaBakaSearch(
    String query,
    int page,
    List<String> langs,
  ) async {
    final encoded = Uri.encodeQueryComponent(query);
    final uri = SecurityGuard.validateExternalUrl(
      '$_mangaBakaApiBase/v1/series/search?q=$encoded&page=$page&limit=24',
    );
    final res = await AppHttpClient.instance.client
        .get(uri, headers: {'User-Agent': WebViewFetcher.sharedUserAgent})
        .timeout(CustomSiteSource._timeout);
    if (res.statusCode != 200) {
      throw Exception('${config.name} API search HTTP ${res.statusCode}');
    }
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    final data = decoded['data'] as List<dynamic>? ?? [];
    return data
        .whereType<Map<String, dynamic>>()
        .map(_mapMangaBakaSeries)
        .toList();
  }

  Future<MangaDetail> _mangaBakaGetDetails(
    String mangaId,
    List<String> langs,
  ) async {
    final cleanId = mangaId.replaceAll(RegExp(r'[^0-9]'), '');
    final targetId = cleanId.isNotEmpty ? cleanId : mangaId;
    final uri = SecurityGuard.validateExternalUrl(
      '$_mangaBakaApiBase/v1/series/$targetId',
    );
    final res = await AppHttpClient.instance.client
        .get(uri, headers: {'User-Agent': WebViewFetcher.sharedUserAgent})
        .timeout(CustomSiteSource._timeout);
    if (res.statusCode != 200) {
      throw Exception('${config.name} API detail HTTP ${res.statusCode}');
    }
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    final data = decoded['data'] as Map<String, dynamic>? ?? decoded;
    final summary = _mapMangaBakaSeries(data);
    final desc = (data['description'] ?? '').toString().trim();
    return MangaDetail(
      id: summary.id,
      sourceId: config.id,
      sourceName: config.name,
      title: summary.title,
      coverUrl: summary.coverUrl,
      mangaType: summary.mangaType,
      description: desc.isNotEmpty
          ? desc
          : 'Metadata from MangaBaka. Use Open in WebView to view external reading links.',
      genres: summary.genres,
      chapters: const [],
    );
  }

}
