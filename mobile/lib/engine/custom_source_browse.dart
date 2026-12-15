part of 'custom_source.dart';

extension _CustomSourceBrowse on CustomSiteSource {
  Future<List<MangaSummary>> _mergeExtraContentCategories(
    List<MangaSummary> baseCards,
    String baseUrl,
    String baseHtml,
    int page,
  ) async {
    if (!baseHtml.contains('"contentRating"') &&
        !baseHtml.contains('"category":"normal"')) {
      return baseCards;
    }
    final hideNsfw =
        await LocalDb.instance.getSetting('hide_nsfw', 'false') == 'true';
    if (hideNsfw) return baseCards;

    final baseUri = Uri.tryParse(baseUrl);
    if (baseUri == null) return baseCards;

    final merged = <MangaSummary>[...baseCards];
    final seenIds = baseCards.map((m) => m.id).toSet();
    for (final entry in const [
      ('sensitive', 'Sensitive'),
      ('nsfw', 'NSFW'),
    ]) {
      final cat = entry.$1;
      final tag = entry.$2;
      final params = Map<String, String>.from(baseUri.queryParameters);
      params['category'] = cat;
      if (page > 1) params['page'] = '$page';
      final catUrl = baseUri.replace(queryParameters: params).toString();
      try {
        var html = await _fetchHtml(catUrl);
        var cards = _parseCards(html);
        if (cards.length <= 3 && WebViewFetcher.instance.isSupported) {
          final rendered = await WebViewFetcher.instance.fetchRenderedHtml(
            catUrl,
          );
          if (rendered != null) {
            final wvCards = _parseCards(rendered);
            if (wvCards.length > cards.length) cards = wvCards;
          }
        }
        for (final m in cards) {
          if (!seenIds.add(m.id)) continue;
          final hasTag = m.genres.any(
            (g) => g.toLowerCase() == tag.toLowerCase(),
          );
          merged.add(
            hasTag ? m : m.copyWith(genres: [...m.genres, tag]),
          );
        }
      } on CloudflareChallengeException {
      rethrow;
    } catch (_) {}
    }
    return merged;
  }

  Future<List<MangaSummary>> _getLatestImpl(int page, List<String> langs) async {
    if (_isV1ListApi) {
      return _v1ListGetLatest(page, langs);
    }
    if (_isMangaBakaApi) {
      return _mangaBakaGetLatest(page, langs);
    }
    if (config.preset == SitePreset.restApi) {
      return _restApiGetLatest(page, langs);
    }
    String? serverTypePath;
    if (activeType != 'All') {
      serverTypePath = _discoveredTypeUrls[activeType];
    }
    final serverSortPath =
        activeSort != 'Default' ? _discoveredSortUrls[activeSort] : null;
    final customLatest = config.selectors['latestPath'];
    final extTemplateUrl = activeSort == 'Popular'
        ? (_resolveExtensionTemplateUrl('popular', page: page) ??
            _resolveExtensionTemplateUrl('latest', page: page))
        : _resolveExtensionTemplateUrl('latest', page: page);
    final url = (serverTypePath != null && serverTypePath.isNotEmpty)
        ? _buildCustomLatestUrl(serverTypePath, page)
        : (serverSortPath != null && serverSortPath.isNotEmpty)
            ? _buildCustomLatestUrl(serverSortPath, page)
            : (extTemplateUrl != null)
                ? extTemplateUrl
                : (customLatest != null &&
                        customLatest.isNotEmpty &&
                        config.preset != SitePreset.htmxArchive)
                    ? _buildCustomLatestUrl(customLatest, page)
                    : switch (config.preset) {
                        SitePreset.htmxArchive => page <= 1
                            ? '$_apiOrigin/manga/'
                            : '$_apiOrigin/manga/page/$page/',
                        SitePreset.mangaStream || SitePreset.madara =>
                          page <= 1 ? '$_base/manga/' : '$_base/manga/page/$page/',
                        SitePreset.inertia =>
                          page <= 1 ? _base : '$_base/manga?page=$page',
                        SitePreset.restApi || SitePreset.generic =>
                          page <= 1 ? _base : '$_base/page/$page/',
                      };
    List<MangaSummary> tagTypeIfActive(List<MangaSummary> list) {
      if (activeType == 'All' || serverTypePath == null) return list;
      return list
          .map((m) => m.mangaType == 'Unknown'
              ? m.copyWith(mangaType: activeType)
              : m)
          .toList();
    }

    try {
      final html = await _fetchHtml(url);
      if (page <= 1 &&
          config.preset == SitePreset.generic &&
          !html.contains('<a ') &&
          !_probedV1Api) {
        _probedV1Api = true;
        final v1Api = await _probeV1ListApiFromHtml(html, _base);
        if (v1Api != null) {
          _discoveredV1ApiBase = v1Api;
          return await _v1ListGetLatest(page, langs);
        }
      }
      final cards = _parseCards(html);
      if (page <= 1) {
        final doc = html_parser.parse(html);
        if (_discoveredLatestPath == null) {
          for (final a in doc.querySelectorAll('a[href*="/latest/"]')) {
            final href = (a.attributes['href'] ?? '').trim();
            if (_isSameHostOrRelative(href)) {
              final p = _chapterPath(href);
              if (p.isNotEmpty) {
                _discoveredLatestPath = p;
                break;
              }
            }
          }
        }
        _discoverSortsFromDoc(doc);
      }
      if (cards.length > 3) {
        final tagged = tagTypeIfActive(cards);
        return (serverTypePath == null && serverSortPath == null)
            ? await _mergeExtraContentCategories(tagged, url, html, page)
            : tagged;
      }
      if (page <= 1) {
        if ((url == _base || cards.length <= 3) &&
            WebViewFetcher.instance.isSupported) {
          final rendered = await WebViewFetcher.instance.fetchRenderedHtml(url);
          if (rendered != null) {
            final wvCards = _parseCards(rendered);
            if (wvCards.length > cards.length) {
              return (serverTypePath == null && serverSortPath == null)
                  ? await _mergeExtraContentCategories(
                      wvCards,
                      url,
                      rendered,
                      page,
                    )
                  : wvCards;
            }
            if (cards.isNotEmpty) return cards;
            final single = _parseSingleMangaFallback(rendered);
            if (single.isNotEmpty) return single;
          }
        }
        if (cards.isNotEmpty) return cards;
        if (url != _base) {
          final baseHtml = await _fetchHtml(_base);
          final baseCards = _parseCards(baseHtml);
          if (baseCards.isNotEmpty) return baseCards;
          final single = _parseSingleMangaFallback(baseHtml);
          if (single.isNotEmpty) return single;
        }
        final single = _parseSingleMangaFallback(html);
        if (single.isNotEmpty) return single;
      }
    } on CloudflareChallengeException {
      rethrow;
    } catch (_) {}

    if (page > 1 && config.preset == SitePreset.generic) {
      final customLatest = config.selectors['latestPath'];
      final path = (customLatest != null && customLatest.isNotEmpty)
          ? customLatest
          : _discoveredLatestPath;
      final candidates = <String>[
        if (path != null && path.isNotEmpty && !path.contains('?'))
          '$_base/$path?page=$page',
        '$_base/?page=$page',
        '$_base/?p=$page',
        '$_base/browse?page=$page',
      ];
      for (final queryUrl in candidates) {
        try {
          final queryPageCards = _parseCards(await _fetchHtml(queryUrl));
          if (queryPageCards.isNotEmpty) return queryPageCards;
        } on CloudflareChallengeException {
      rethrow;
    } catch (_) {}
      }
      return const [];
    }

    if (WebViewFetcher.instance.isSupported) {
      final rendered = await WebViewFetcher.instance.fetchRenderedHtml(
        url,
        priority: _foregroundRequests > 0,
      );
      if (rendered != null) {
        final wvCards = _parseCards(rendered);
        if (wvCards.isNotEmpty) return wvCards;
        if (page <= 1) {
          final single = _parseSingleMangaFallback(rendered);
          if (single.isNotEmpty) return single;
        }
      }
    }
    if (page > 1) return const [];
    final baseHtml = await _fetchHtml(_base);
    final baseCards = _parseCards(baseHtml);
    if (baseCards.isNotEmpty) return baseCards;
    return _parseSingleMangaFallback(baseHtml);
  }

  Future<List<MangaSummary>> _searchImpl(
    String query,
    int page,
    List<String> langs,
  ) async {
    if (_isV1ListApi) {
      return _v1ListSearch(query, page, langs);
    }
    if (_isMangaBakaApi) {
      return _mangaBakaSearch(query, page, langs);
    }
    if (config.preset == SitePreset.restApi) {
      return _restApiSearch(query, page, langs);
    }
    final encoded = Uri.encodeQueryComponent(query);
    final customSearch = config.selectors['searchPath'];
    final extSearchUrl =
        _resolveExtensionTemplateUrl('search', page: page, query: query);
    final url = extSearchUrl ??
        ((customSearch != null && customSearch.isNotEmpty)
            ? _buildCustomSearchUrl(customSearch, encoded, page)
            : config.preset == SitePreset.htmxArchive
                ? (page <= 1
                    ? '$_apiOrigin/?post_type=manga&s=$encoded'
                    : '$_apiOrigin/page/$page/?post_type=manga&s=$encoded')
                : switch (config.preset) {
                    SitePreset.madara => page <= 1
                        ? '$_base/?s=$encoded&post_type=wp-manga'
                        : '$_base/page/$page/?s=$encoded&post_type=wp-manga',
                    SitePreset.inertia => page <= 1
                        ? '$_base/manga?search=$encoded'
                        : '$_base/manga?search=$encoded&page=$page',
                    _ => page <= 1
                        ? '$_base/?s=$encoded'
                        : '$_base/page/$page/?s=$encoded',
                  });
    try {
      final cards = _parseCards(await _fetchHtml(url));
      if (cards.isNotEmpty) return cards;
    } on CloudflareChallengeException {
      rethrow;
    } catch (_) {}
    if (customSearch == null && config.preset == SitePreset.generic) {
      for (final altUrl in [
        page <= 1
            ? '$_base/?view=home&q=$encoded'
            : '$_base/?view=home&q=$encoded&p=$page',
        '$_base/browse?keyword=$encoded&page=$page',
      ]) {
        try {
          final altCards = _parseCards(await _fetchHtml(altUrl));
          if (altCards.isNotEmpty) return altCards;
        } on CloudflareChallengeException {
      rethrow;
    } catch (_) {}
      }
    }
    if (WebViewFetcher.instance.isSupported) {
      final rendered = await WebViewFetcher.instance.fetchRenderedHtml(
        url,
        priority: _foregroundRequests > 0,
      );
      if (rendered != null) {
        final wvCards = _parseCards(rendered);
        if (wvCards.isNotEmpty) return wvCards;
      }
    }
    if (page <= 1 && config.preset == SitePreset.generic) {
      try {
        final single = _parseSingleMangaFallback(await _fetchHtml(_base));
        if (single.isNotEmpty) {
          final qLower = query.toLowerCase();
          final titleLower = single.first.title.toLowerCase();
          if (qLower.isEmpty ||
              titleLower.contains(qLower) ||
              config.name.toLowerCase().contains(qLower)) {
            return single;
          }
        }
      } on CloudflareChallengeException {
      rethrow;
    } catch (_) {}
    }
    if (config.preset != SitePreset.inertia || page > 1) return const [];
    return _parseCards(await _fetchHtml(_base));
  }
}
