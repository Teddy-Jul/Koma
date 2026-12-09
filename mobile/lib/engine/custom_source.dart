import 'dart:convert';
import 'package:html/parser.dart' as html_parser;

import '../models/manga.dart';
import 'compare.dart';
import 'http_client.dart';
import 'manga_source.dart';
import 'security.dart';
import 'webview_fetcher.dart';

enum SitePreset { komiku, mangaStream, madara, inertia, generic }

class CustomSourceConfig {
  final String id;
  final String name;
  final String baseUrl;
  final List<String> langs;
  final String description;
  final SitePreset preset;
  final Map<String, String> selectors;

  const CustomSourceConfig({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.langs,
    required this.description,
    required this.preset,
    this.selectors = const {},
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'base_url': baseUrl,
        'langs': langs.join(','),
        'description': description,
        'preset': selectors.isEmpty
            ? preset.name
            : '${preset.name}|${jsonEncode(selectors)}',
      };

  factory CustomSourceConfig.fromMap(Map<String, dynamic> map) {
    final rawPreset = map['preset'] as String? ?? 'generic';
    final parts = rawPreset.split('|');
    final presetStr = parts.first;
    final preset = SitePreset.values.firstWhere(
      (p) => p.name == presetStr,
      orElse: () => SitePreset.generic,
    );
    var parsedSelectors = <String, String>{};
    if (parts.length > 1) {
      try {
        final decoded = jsonDecode(parts.sublist(1).join('|'));
        if (decoded is Map) {
          parsedSelectors = decoded.map(
            (k, v) => MapEntry(k.toString(), v.toString()),
          );
        }
      } catch (_) {}
    }
    return CustomSourceConfig(
      id: map['id'] as String? ?? '',
      name: map['name'] as String? ?? '',
      baseUrl: map['base_url'] as String? ?? '',
      langs: (map['langs'] as String? ?? 'id,en')
          .split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList(),
      description: map['description'] as String? ?? '',
      preset: preset,
      selectors: parsedSelectors,
    );
  }

  factory CustomSourceConfig.fromJson(Map<String, dynamic> json) {
    final presetStr = json['preset'] as String? ?? 'generic';
    final preset = SitePreset.values.firstWhere(
      (p) => p.name == presetStr,
      orElse: () => SitePreset.generic,
    );
    final rawSel = json['selectors'] as Map<String, dynamic>? ?? {};
    return CustomSourceConfig(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      baseUrl: json['base_url'] as String? ?? '',
      langs: (json['langs'] as List<dynamic>? ?? ['en'])
          .map((e) => e.toString())
          .toList(),
      description: json['description'] as String? ?? '',
      preset: preset,
      selectors: rawSel.map((k, v) => MapEntry(k, v.toString())),
    );
  }
}

SitePreset detectSitePreset(String html, String url) {
  if (html.contains('data-page="') || html.contains('title inertia')) {
    return SitePreset.inertia;
  }
  if (url.contains('komiku') ||
      html.contains('bgei') ||
      html.contains('Daftar_Chapter')) {
    return SitePreset.komiku;
  }
  if (html.contains('listupd') ||
      html.contains('bsx') ||
      html.contains('readerarea')) {
    return SitePreset.mangaStream;
  }
  if (html.contains('page-item-detail') ||
      html.contains('wp-manga') ||
      html.contains('reading-content')) {
    return SitePreset.madara;
  }
  return SitePreset.generic;
}

/// Auto-detect whether a website is primarily Indonesian (`id`) or English (`en`).
List<String> detectSiteLangs(String html, String url) {
  final lower = html.toLowerCase();
  final doc = html_parser.parse(html);
  final htmlLang =
      (doc.querySelector('html')?.attributes['lang'] ?? '').toLowerCase();

  var idScore = 0;
  var enScore = 0;

  if (htmlLang.startsWith('id')) idScore += 4;
  if (htmlLang.startsWith('en')) enScore += 4;
  if (url.toLowerCase().endsWith('.id') || url.toLowerCase().contains('.id/')) {
    idScore += 3;
  }

  const idKeywords = [
    'baca komik',
    'bahasa indonesia',
    'komik indo',
    'hari yang lalu',
    'sinopsis',
    'terbaru',
  ];
  const enKeywords = [
    'read manga',
    'read manhua',
    'read manhwa',
    'latest releases',
    'days ago',
    'chapters',
  ];

  for (final kw in idKeywords) {
    if (lower.contains(kw)) idScore += 2;
  }
  for (final kw in enKeywords) {
    if (lower.contains(kw)) enScore += 2;
  }

  if (idScore > enScore) return const ['id'];
  return const ['en'];
}

Future<CustomSourceConfig> buildCustomConfigFromUrl({
  required String rawUrl,
  String? name,
  List<String>? langs,
}) async {
  final formatted = (rawUrl.startsWith('http://') || rawUrl.startsWith('https://'))
      ? rawUrl.trim()
      : 'https://${rawUrl.trim()}';
  final parsed = SecurityGuard.validateExternalUrl(formatted);
  final baseUrl = '${parsed.scheme}://${parsed.host}';

  String html = '';
  try {
    final cookie = await WebViewFetcher.instance.getCookiesForUrl(baseUrl);
    final res = await AppHttpClient.instance.client.get(
      Uri.parse(baseUrl),
      headers: {
        'User-Agent': WebViewFetcher.sharedUserAgent,
        if (cookie.isNotEmpty) 'Cookie': cookie,
      },
    ).timeout(const Duration(seconds: 15));
    if (res.statusCode == 200) {
      html = utf8.decode(res.bodyBytes, allowMalformed: true);
    } else if (WebViewFetcher.instance.isSupported) {
      html = await WebViewFetcher.instance.fetchRenderedHtml(baseUrl) ?? '';
    }
  } catch (_) {
    if (WebViewFetcher.instance.isSupported) {
      html = await WebViewFetcher.instance.fetchRenderedHtml(baseUrl) ?? '';
    }
  }

  final preset = detectSitePreset(html, baseUrl);
  final detectedLangs =
      (langs != null && langs.isNotEmpty) ? langs : detectSiteLangs(html, baseUrl);
  final hostClean = parsed.host.replaceFirst('www.', '');
  final id = hostClean.replaceAll('.', '-').toLowerCase();

  return CustomSourceConfig(
    id: id,
    name: (name != null && name.trim().isNotEmpty) ? name.trim() : hostClean,
    baseUrl: baseUrl,
    langs: detectedLangs,
    description: 'Custom site (${preset.name} layout)',
    preset: preset,
  );
}

class CustomSiteSource extends MangaSource {
  final CustomSourceConfig config;
  static const Duration _timeout = Duration(seconds: 15);
  static const String _ua = WebViewFetcher.sharedUserAgent;
  String _cachedCookie = '';

  CustomSiteSource(this.config);

  String get _base => config.baseUrl.replaceAll(RegExp(r'/+$'), '');

  @override
  SourceStatusInfo get info => SourceStatusInfo(
        id: config.id,
        name: config.name,
        baseUrl: config.baseUrl,
        langs: config.langs,
        description: config.description,
        enabled: true,
      );

  @override
  Map<String, String> get imageHeaders => {
        'Referer': '$_base/',
        'User-Agent': _ua,
        if (_cachedCookie.isNotEmpty) 'Cookie': _cachedCookie,
      };

  Future<String> _fetchHtml(String url) async {
    final cookie = await WebViewFetcher.instance.getCookiesForUrl(url);
    if (cookie.isNotEmpty) _cachedCookie = cookie;
    final headers = {
      ...imageHeaders,
      if (cookie.isNotEmpty) 'Cookie': cookie,
    };
    try {
      final res = await AppHttpClient.instance.client
          .get(Uri.parse(url), headers: headers)
          .timeout(_timeout);
      if (res.statusCode == 200) {
        return utf8.decode(res.bodyBytes, allowMalformed: true);
      }
      if ((res.statusCode == 403 || res.statusCode == 503) &&
          WebViewFetcher.instance.isSupported) {
        final rendered = await WebViewFetcher.instance.fetchRenderedHtml(url);
        if (rendered != null && rendered.isNotEmpty) return rendered;
      }
      throw Exception('${config.name} HTTP ${res.statusCode}');
    } catch (e) {
      if (WebViewFetcher.instance.isSupported) {
        final rendered = await WebViewFetcher.instance.fetchRenderedHtml(url);
        if (rendered != null && rendered.isNotEmpty) return rendered;
      }
      rethrow;
    }
  }

  String _normalizeUrl(String? url) {
    if (url == null || url.isEmpty) return '';
    if (url.startsWith('//')) return 'https:$url';
    if (url.startsWith('/')) return '$_base$url';
    return url;
  }

  String _slug(String? href) {
    if (href == null || href.isEmpty) return '';
    final uri = Uri.tryParse(href.trim());
    final path = (uri != null ? uri.path : href.trim())
        .replaceFirst(RegExp(r'^/'), '')
        .replaceFirst(RegExp(r'^(manga|komik|series)/'), '')
        .replaceFirst(RegExp(r'/$'), '');
    if (uri != null && uri.queryParameters.containsKey('title_no')) {
      return '$path?${uri.query}';
    }
    return path;
  }

  /// Preserve full path for chapter URLs (e.g. `manga/magic-emperor/chapter-945`)
  /// so Madara/MangaStream/custom sites do not lose their route prefix.
  String _chapterPath(String? href) {
    if (href == null || href.isEmpty) return '';
    final uri = Uri.tryParse(href.trim());
    final path = uri != null ? uri.path : href.trim();
    return path.replaceAll(RegExp(r'^/+|/+$'), '');
  }

  List<MangaSummary> _parseCards(String body) {
    final doc = html_parser.parse(body);

    final inertiaRaw =
        doc.querySelector('#app[data-page], [data-page]')?.attributes['data-page'];
    if (inertiaRaw != null && inertiaRaw.isNotEmpty) {
      final inertiaCards = _parseInertiaCards(inertiaRaw);
      if (inertiaCards.isNotEmpty) return inertiaCards;
    }

    List<MangaSummary>? smartCards;
    if (config.preset == SitePreset.generic && config.selectors.isEmpty) {
      smartCards = _parseSmartGenericCards(doc);
    }

    late String cardSel, linkSel, titleSel, imgSel, chSel;
    switch (config.preset) {
      case SitePreset.komiku:
        cardSel = '.bge, article.ls2, .ls4';
        linkSel = '.kan a, .bgei a, .ls2v a, .ls2j h3 a, a';
        titleSel = '.kan h3, .ls2j h3 a, h3, h4';
        imgSel = '.bgei img, .ls2v img, img';
        chSel = '.new1 a, .up, .ls2l';
        break;
      case SitePreset.mangaStream:
        cardSel = '.bs, .utao .uta';
        linkSel = '.bsx a, a';
        titleSel = '.tt, h3, h4, a';
        imgSel = 'img';
        chSel = '.epxs, .lsch a, span.ep';
        break;
      case SitePreset.madara:
        cardSel = '.page-item-detail, .c-tabs-item__content';
        linkSel = '.item-thumb a, .post-title a, a';
        titleSel = '.post-title h3, .post-title a, h3';
        imgSel = 'img';
        chSel = '.chapter-item .chapter a, .latest-chap .chapter a';
        break;
      case SitePreset.inertia:
      case SitePreset.generic:
        cardSel =
            'article, .card, .item, .manga-item, .manga-card, .post-item, .c-tabs-item__content, .page-item-detail, .bs, li';
        linkSel = 'a';
        titleSel =
            '.subj, .title, .name, .manga-title, .post-title, h2, h3, h4, h5';
        imgSel = 'img';
        chSel = '.chapter, .ep, .epxs, .lsch a, [class*="chap"]';
        break;
    }

    cardSel = config.selectors['card'] ?? cardSel;
    linkSel = config.selectors['link'] ?? linkSel;
    titleSel = config.selectors['title'] ?? titleSel;
    imgSel = config.selectors['image'] ?? imgSel;
    chSel = config.selectors['chapter'] ?? chSel;

    final results = <MangaSummary>[];
    final seen = <String>{};
    for (final card in doc.querySelectorAll(cardSel)) {
      final href =
          card.attributes['href'] ?? card.querySelector(linkSel)?.attributes['href'];
      final id = _slug(href);
      if (id.isEmpty || !seen.add(id)) continue;

      final img = card.querySelector(imgSel);
      final coverUrl = _normalizeUrl(
        img?.attributes['data-src'] ??
            img?.attributes['data-lazy-src'] ??
            img?.attributes['src'],
      );
      if (config.preset == SitePreset.generic &&
          config.selectors.isEmpty &&
          coverUrl.isEmpty) {
        continue;
      }

      const ignoredGenericTitles = {
        'read',
        'read now',
        'read more',
        'continue',
        'view',
        'start reading',
        'home',
        'original',
        'originals',
        'canvas',
        'my',
        'webtoon',
        'webtoons',
        'popular',
        'genres',
        'genre',
        'ranking',
        'rankings',
        'menu',
        'login',
        'sign in',
        'search',
        'logo',
      };
      var title = '';
      for (final el in card.querySelectorAll(titleSel)) {
        final t = el.text.trim();
        if (t.isEmpty ||
            RegExp(r'^[\d\s.#"\x27]+$').hasMatch(t) ||
            ignoredGenericTitles.contains(t.toLowerCase())) {
          continue;
        }
        title = t;
        break;
      }
      if (title.isEmpty) {
        title = (img?.attributes['alt'] ??
                card.attributes['title'] ??
                card.querySelector('a[title]')?.attributes['title'] ??
                '')
            .trim();
      }
      // Strip concatenated type badge prefixes like "ManhuaMagic Emperor"
      title = title
          .replaceFirst(RegExp(r'^(Manga|Manhwa|Manhua)(?=[A-Z0-9])'), '')
          .trim();
      if (title.length <= 1 ||
          title.length > 140 ||
          RegExp(r'^[\d\s.#"\x27]+$').hasMatch(title) ||
          ignoredGenericTitles.contains(title.toLowerCase())) {
        continue;
      }
      final latestCh = card.querySelector(chSel)?.text.trim();

      results.add(
        MangaSummary(
          id: id,
          sourceId: config.id,
          sourceName: config.name,
          title: title,
          coverUrl: coverUrl,
          latestChapter: (latestCh != null && latestCh.isNotEmpty) ? latestCh : null,
          chapterNumber: parseChapterNumber(latestCh),
          mangaType: 'Unknown',
          langs: config.langs,
        ),
      );
    }
    if (smartCards != null && smartCards.length > results.length) {
      return smartCards;
    }
    if (results.isEmpty) {
      return smartCards ?? _parseSmartGenericCards(doc);
    }
    return results;
  }

  /// Smart fallback for unknown websites: finds any link containing an image
  /// whose URL looks like a manga/comic/series page, without needing custom selectors.
  List<MangaSummary> _parseSmartGenericCards(dynamic doc) {
    final results = <MangaSummary>[];
    final seen = <String>{};
    final routeHint = RegExp(
      r'/(mangas?|komiks?|series|comics?|title|manhwas?|manhuas?|webtoons?)/',
      caseSensitive: false,
    );

    const ignoredTitles = {
      'read',
      'read now',
      'read more',
      'continue',
      'view',
      'start reading',
      'home',
      'original',
      'originals',
      'canvas',
      'my',
      'webtoon',
      'webtoons',
      'popular',
      'genres',
      'genre',
      'ranking',
      'rankings',
      'menu',
      'login',
      'sign in',
      'search',
      'logo',
    };

    for (final a in doc.querySelectorAll('a')) {
      final href = (a.attributes['href'] ?? '').toString();
      if (href.isEmpty ||
          (!routeHint.hasMatch(href) && !href.contains('title_no='))) {
        continue;
      }
      if (href.contains('chapter') || href.contains('/ch-')) continue;

      // Skip navigation/header/footer links
      var inNav = false;
      var cur = a.parent;
      while (cur != null) {
        final tag = (cur.localName ?? '').toLowerCase();
        if (tag == 'nav' || tag == 'header' || tag == 'footer') {
          inNav = true;
          break;
        }
        cur = cur.parent;
      }
      if (inNav) continue;

      final img = a.querySelector('img');
      if (img == null) continue;

      final id = _slug(href);
      if (id.isEmpty || !seen.add(id)) continue;

      String title = '';
      for (final el in a.querySelectorAll('.subj, .title, .name, h2, h3, h4, h5')) {
        final t = el.text.toString().trim();
        if (t.isEmpty) continue;
        if (RegExp(r'^[\d\s.#"\x27]+$').hasMatch(t)) continue;
        if (ignoredTitles.contains(t.toLowerCase())) continue;
        title = t;
        break;
      }
      if (title.isEmpty) {
        title = (img.attributes['alt'] ?? a.attributes['title'] ?? '')
            .toString()
            .trim();
      }
      if (title.isEmpty) {
        final parent = a.parent?.parent ?? a.parent;
        if (parent != null) {
          for (final el in parent.querySelectorAll(
            '.subj, .title, .name, .manga-title, .post-title, h2, h3, h4, h5',
          )) {
            final t = el.text.toString().trim();
            if (t.isEmpty ||
                RegExp(r'^[\d\s.#"\x27]+$').hasMatch(t) ||
                ignoredTitles.contains(t.toLowerCase())) {
              continue;
            }
            title = t;
            break;
          }
        }
      }
      title = title
          .replaceFirst(RegExp(r'^(Manga|Manhwa|Manhua)(?=[A-Z0-9])'), '')
          .trim();
      if (title.length <= 1 ||
          title.length > 140 ||
          RegExp(r'^[\d\s.#"\x27]+$').hasMatch(title) ||
          ignoredTitles.contains(title.toLowerCase())) {
        continue;
      }

      final coverUrl = _normalizeUrl(
        (img.attributes['data-src'] ??
                img.attributes['data-lazy-src'] ??
                img.attributes['src'])
            ?.toString(),
      );

      final chMatch = RegExp(
        r'\b(?:(?:Ch(?:apter)?|Ep(?:isode)?)\.?\s*\d+(?:\.\d+)?)\b',
        caseSensitive: false,
      ).firstMatch(a.text);
      final chText = chMatch?.group(0)?.trim();
      final chNum = parseChapterNumber(chText);

      results.add(
        MangaSummary(
          id: id,
          sourceId: config.id,
          sourceName: config.name,
          title: title,
          coverUrl: coverUrl,
          latestChapter: chText,
          chapterNumber: chNum,
          mangaType: 'Unknown',
          langs: config.langs,
        ),
      );
    }
    return results;
  }

  List<MangaSummary> _parseInertiaCards(String rawDataPage) {
    try {
      final decoded = jsonDecode(rawDataPage) as Map<String, dynamic>;
      final props = decoded['props'] as Map<String, dynamic>? ?? {};
      final candidates = <dynamic>[
        if (props['latestMangaUpdates'] is List)
          ...(props['latestMangaUpdates'] as List),
        if (props['popularManga'] is List) ...(props['popularManga'] as List),
        if (props['trendingManga'] is List) ...(props['trendingManga'] as List),
        if (props['mangas'] is Map && (props['mangas'] as Map)['data'] is List)
          ...((props['mangas'] as Map)['data'] as List),
        if (props['mangas'] is List) ...(props['mangas'] as List),
      ];

      final results = <MangaSummary>[];
      final seen = <String>{};
      for (final entry in candidates) {
        if (entry is! Map<String, dynamic>) continue;
        final slug = entry['slug']?.toString() ?? '';
        final title = entry['title']?.toString().trim() ?? '';
        if (slug.isEmpty || title.isEmpty || !seen.add(slug)) continue;

        final poster = _normalizeUrl(
          (entry['poster'] ?? entry['cover'] ?? entry['image'])?.toString(),
        );
        Map<String, dynamic>? lastCh =
            entry['last_chapter'] as Map<String, dynamic>?;
        if (lastCh == null &&
            entry['chapters'] is List &&
            (entry['chapters'] as List).isNotEmpty) {
          final first = (entry['chapters'] as List).first;
          if (first is Map<String, dynamic>) {
            lastCh = first;
          }
        }
        final chNum = (lastCh?['chapter_number'] as num?)?.toDouble() ??
            parseChapterNumber(lastCh?['title']?.toString());
        final chLabel = lastCh?['title']?.toString() ??
            (chNum > 0 ? 'Chapter ${chNum == chNum.roundToDouble() ? chNum.toInt() : chNum}' : null);

        final genres = (entry['genres'] as List<dynamic>? ?? [])
            .map((g) => g is Map ? (g['name']?.toString() ?? '') : g.toString())
            .where((s) => s.isNotEmpty)
            .toList();

        results.add(
          MangaSummary(
            id: slug,
            sourceId: config.id,
            sourceName: config.name,
            title: title,
            coverUrl: poster,
            latestChapter: chLabel,
            chapterNumber: chNum,
            mangaType: entry['type']?.toString() ?? 'Unknown',
            status: entry['status']?.toString(),
            langs: config.langs,
            genres: genres,
          ),
        );
      }
      return results;
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<List<MangaSummary>> getLatest(int page, List<String> langs) async {
    final customLatest = config.selectors['latestPath'];
    final url = (customLatest != null && customLatest.isNotEmpty)
        ? '$_base/$customLatest'
        : switch (config.preset) {
            SitePreset.komiku =>
              page <= 1 ? '$_base/pustaka/' : '$_base/pustaka/page/$page/',
            SitePreset.mangaStream || SitePreset.madara =>
              page <= 1 ? '$_base/manga/' : '$_base/manga/page/$page/',
            SitePreset.inertia || SitePreset.generic => _base,
          };
    try {
      final cards = _parseCards(await _fetchHtml(url));
      if (cards.isNotEmpty) return cards;
      if (url == _base && WebViewFetcher.instance.isSupported) {
        final rendered = await WebViewFetcher.instance.fetchRenderedHtml(url);
        if (rendered != null) return _parseCards(rendered);
      }
      if (url != _base) {
        final baseCards = _parseCards(await _fetchHtml(_base));
        if (baseCards.isNotEmpty) return baseCards;
      }
    } catch (_) {}
    if (WebViewFetcher.instance.isSupported) {
      final rendered = await WebViewFetcher.instance.fetchRenderedHtml(url);
      if (rendered != null) {
        final wvCards = _parseCards(rendered);
        if (wvCards.isNotEmpty) return wvCards;
      }
    }
    return _parseCards(await _fetchHtml(_base));
  }

  @override
  Future<List<MangaSummary>> search(
    String query,
    int page,
    List<String> langs,
  ) async {
    final encoded = Uri.encodeQueryComponent(query);
    final customSearch = config.selectors['searchPath'];
    final url = (customSearch != null && customSearch.isNotEmpty)
        ? '$_base/${customSearch.replaceAll('{query}', encoded)}'
        : switch (config.preset) {
            SitePreset.madara => '$_base/?s=$encoded&post_type=wp-manga',
            SitePreset.inertia => '$_base/manga?search=$encoded',
            _ => '$_base/?s=$encoded',
          };
    try {
      final cards = _parseCards(await _fetchHtml(url));
      if (cards.isNotEmpty) return cards;
    } catch (_) {}
    if (WebViewFetcher.instance.isSupported) {
      final rendered = await WebViewFetcher.instance.fetchRenderedHtml(url);
      if (rendered != null) {
        final wvCards = _parseCards(rendered);
        if (wvCards.isNotEmpty) return wvCards;
      }
    }
    if (config.preset != SitePreset.inertia) return const [];
    return _parseCards(await _fetchHtml(_base));
  }

  @override
  Future<MangaDetail> getMangaDetails(String mangaId, List<String> langs) async {
    final clean = mangaId.replaceAll(RegExp(r'^/+|/+$'), '');
    final detailPath = config.selectors['detailPath'];
    final candidates = <String>[
      if (clean.contains('/')) ...[
        '$_base/$clean',
        '$_base/$clean/',
      ],
      if (detailPath != null && detailPath.isNotEmpty) ...[
        '$_base/$detailPath/$clean',
        '$_base/$detailPath/$clean/',
      ],
      if (config.preset == SitePreset.mangaStream) ...[
        '$_base/komik/$clean/',
        '$_base/komik/$clean',
      ],
      '$_base/manga/$clean/',
      '$_base/manga/$clean',
      '$_base/comics/$clean',
      '$_base/comics/$clean/',
      '$_base/komik/$clean/',
      '$_base/komik/$clean',
      '$_base/series/$clean/',
      '$_base/series/$clean',
      '$_base/comic/$clean/',
      '$_base/comic/$clean',
      '$_base/title/$clean/',
      '$_base/title/$clean',
    ];

    String? body;
    Object? lastErr;
    for (final url in candidates.toSet()) {
      try {
        body = await _fetchHtml(url);
        break;
      } catch (e) {
        lastErr = e;
      }
    }
    if (body == null) {
      throw lastErr ?? Exception('${config.name} detail HTTP 404');
    }
    final doc = html_parser.parse(body);

    final inertiaRaw =
        doc.querySelector('#app[data-page], [data-page]')?.attributes['data-page'];
    if (inertiaRaw != null && inertiaRaw.isNotEmpty) {
      final inertiaDetail = _parseInertiaDetail(inertiaRaw, clean);
      if (inertiaDetail != null) return inertiaDetail;
    }

    final title =
        doc.querySelector('h1, .entry-title, #Judul h1')?.text.trim() ?? clean;
    final img = doc.querySelector('.thumb img, .summary_image img, .ims img');
    final coverUrl = _normalizeUrl(
      img?.attributes['data-src'] ?? img?.attributes['src'],
    );
    final desc = doc
            .querySelector(
              '.summary, .entry-content p, .summary__content p, .desc, #Sinopsis p',
            )
            ?.text
            .trim() ??
        'No synopsis available.';
    final genres = doc
        .querySelectorAll('.mgen a, .genres-content a, ul.genre li a')
        .map((e) => e.text.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    final chapters = <ChapterSummary>[];
    final seen = <String>{};
    final chapterSelector = config.selectors['chapterLink'] ??
        "#chapterlist li a, .wp-manga-chapter a, #Daftar_Chapter td.judulseries a, .lchx a, .chapters a, .chapter-list a, .list-chapter a, a[href*='/chapter/'], a[href*='/chapter-'], a[href*='-chapter-'], a[href*='chapter-'], a[href*='/ch-'], a[href*='/ch/'], a[href*='episode_no=']";
    for (final a in doc.querySelectorAll(chapterSelector)) {
      final chId = _chapterPath(a.attributes['href']);
      if (chId.isEmpty || !seen.add(chId)) continue;

      // Prefer chapter number from URL slug (e.g. "...-chapter-946") so
      // concatenated relative dates like "Chapter 9461 hari yang lalu" do not
      // corrupt the number into 9461.
      final slugMatch =
          RegExp(r'(?:chapter|ch)[-_](\d+(?:\.\d+)?)', caseSensitive: false)
              .firstMatch(chId);
      final rawText = a.text.trim();
      final cleanTitle = rawText
          .replaceFirst(
            RegExp(
              r'\s*\d+\s*(?:hari|minggu|bulan|tahun|jam|menit|detik)\s*yang\s*lalu.*$',
              caseSensitive: false,
            ),
            '',
          )
          .replaceFirst(
            RegExp(
              r'\s*\d+\s*(?:day|week|month|year|hour|minute)s?\s*ago.*$',
              caseSensitive: false,
            ),
            '',
          )
          .trim();

      final num = slugMatch != null
          ? (double.tryParse(slugMatch.group(1)!) ?? 0.0)
          : parseChapterNumber(cleanTitle);
      final number = num > 0
          ? (num == num.roundToDouble() ? num.toInt().toString() : num.toString())
          : (cleanTitle.isNotEmpty ? cleanTitle : chId);
      chapters.add(
        ChapterSummary(
          id: chId,
          number: number,
          title: 'Chapter $number',
          lang: config.langs.isNotEmpty ? config.langs.first : null,
        ),
      );
    }

    return MangaDetail(
      id: clean,
      sourceId: config.id,
      sourceName: config.name,
      title: title.isNotEmpty ? title : clean,
      coverUrl: coverUrl,
      mangaType: 'Unknown',
      description: desc,
      genres: genres,
      chapters: chapters,
    );
  }

  @override
  Future<ChapterPages> getChapterPages(String chapterId, {String? mangaId}) async {
    final clean = chapterId.replaceAll(RegExp(r'^/+|/+$'), '');
    final candidates = <String>[
      '$_base/$clean',
      '$_base/$clean/',
      if (!clean.startsWith('manga/')) '$_base/manga/$clean/',
      if (mangaId != null && mangaId.isNotEmpty && !clean.contains('/'))
        '$_base/manga/$mangaId/$clean/',
    ];

    String? body;
    String? loadedUrl;
    Object? lastErr;
    for (final url in candidates) {
      try {
        body = await _fetchHtml(url);
        loadedUrl = url;
        break;
      } catch (e) {
        lastErr = e;
      }
    }
    if (body == null || loadedUrl == null) {
      throw lastErr ?? Exception('${config.name} failed to load chapter');
    }

    final doc = html_parser.parse(body);

    final inertiaRaw =
        doc.querySelector('#app[data-page], [data-page]')?.attributes['data-page'];
    if (inertiaRaw != null && inertiaRaw.isNotEmpty) {
      final inertiaPages =
          _parseInertiaChapterPages(inertiaRaw, clean, mangaId ?? '');
      if (inertiaPages != null) return inertiaPages;
    }

    final title = doc.querySelector('h1, .entry-title')?.text.trim() ?? clean;
    final pageSelector = config.selectors['pageImage'] ??
        '#readerarea img, .reading-content img, #Baca_Komik img, #chimg-auh img, #_imageList img, .viewer_img img, main img, article img';
    var pages = _extractPageImgs(doc.querySelectorAll(pageSelector));

    // Fallback 1: scan all body <img> tags when site has no <main>/<article>
    if (pages.isEmpty) {
      pages = _extractPageImgs(doc.querySelectorAll('body img'));
    }

    // Fallback 2: extract chapter image URLs embedded in Next.js RSC / script payloads
    if (pages.isEmpty ||
        pages.every((u) =>
            u.contains('Coming%20Soon') || u.contains('img%20link'))) {
      final scriptUrls = RegExp(
        r'https?://[^"\\\s<>]+\.(?:webp|jpg|jpeg|png)(?:\?[^"\\\s<>]*)?',
        caseSensitive: false,
      )
          .allMatches(body)
          .map((m) => m.group(0)!)
          .where((u) =>
              (u.contains('/chapter') ||
                  u.contains('/upload') ||
                  u.contains('/M/')) &&
              !u.contains('Coming%20Soon') &&
              !u.contains('img%20link') &&
              !u.contains('cover') &&
              !u.contains('thumbnail') &&
              !u.contains('logo') &&
              !u.contains('avatar'))
          .toSet()
          .toList();
      if (scriptUrls.isNotEmpty) {
        pages = scriptUrls;
      }
    }

    // Fallback 3: WebView JS-rendered DOM fallback if no real panels found
    if (pages.isEmpty && WebViewFetcher.instance.isSupported) {
      final rendered =
          await WebViewFetcher.instance.fetchRenderedHtml(loadedUrl);
      if (rendered != null) {
        final wvDoc = html_parser.parse(rendered);
        pages = _extractPageImgs(wvDoc.querySelectorAll(pageSelector));
        if (pages.isEmpty) {
          pages = _extractPageImgs(wvDoc.querySelectorAll('body img'));
        }
      }
    }

    return ChapterPages(
      chapterId: clean,
      mangaId: mangaId ?? '',
      sourceId: config.id,
      title: title.isNotEmpty ? title : clean,
      pages: pages,
    );
  }

  List<String> _extractPageImgs(List<dynamic> imgs) {
    return imgs
        .map((img) => _normalizeUrl(
              (img.attributes['data-url'] ??
                      img.attributes['data-src'] ??
                      img.attributes['data-lazy-src'] ??
                      img.attributes['src'])
                  ?.toString(),
            ))
        .where((u) =>
            u.isNotEmpty &&
            !u.contains('loading') &&
            !u.contains('logo') &&
            !u.contains('avatar') &&
            !u.contains('histats') &&
            !u.contains('Coming%20Soon') &&
            !u.contains('img%20link') &&
            !u.endsWith('.svg') &&
            !u.endsWith('.gif'))
        .toList();
  }

  MangaDetail? _parseInertiaDetail(String rawDataPage, String fallbackId) {
    try {
      final decoded = jsonDecode(rawDataPage) as Map<String, dynamic>;
      final props = decoded['props'] as Map<String, dynamic>? ?? {};
      final manga = props['manga'] as Map<String, dynamic>?;
      if (manga == null) return null;

      final slug = manga['slug']?.toString() ?? fallbackId;
      final genres = (manga['genres'] as List<dynamic>? ?? [])
          .map((g) => g is Map ? (g['name']?.toString() ?? '') : g.toString())
          .where((s) => s.isNotEmpty)
          .toList();

      final chapters = <ChapterSummary>[];
      for (final ch in (manga['chapters'] as List<dynamic>? ?? [])) {
        if (ch is! Map<String, dynamic>) continue;
        final chNum = ch['chapter_number'];
        final numStr = chNum != null
            ? (chNum is num && chNum == chNum.roundToDouble()
                ? chNum.toInt().toString()
                : chNum.toString())
            : (ch['slug']?.toString() ?? '0');
        chapters.add(
          ChapterSummary(
            id: 'manga/$slug/chapter/$numStr',
            number: numStr,
            title: ch['title']?.toString() ?? 'Chapter $numStr',
            lang: config.langs.isNotEmpty ? config.langs.first : null,
          ),
        );
      }

      return MangaDetail(
        id: slug,
        sourceId: config.id,
        sourceName: config.name,
        title: manga['title']?.toString() ?? slug,
        coverUrl: _normalizeUrl(
          (manga['poster'] ?? manga['cover'])?.toString(),
        ),
        mangaType: manga['type']?.toString() ?? 'Unknown',
        status: manga['status']?.toString(),
        author: manga['author']?.toString(),
        description: manga['synopsis']?.toString() ?? 'No synopsis available.',
        genres: genres,
        chapters: chapters,
      );
    } catch (_) {
      return null;
    }
  }

  ChapterPages? _parseInertiaChapterPages(
    String rawDataPage,
    String chapterId,
    String mangaId,
  ) {
    try {
      final decoded = jsonDecode(rawDataPage) as Map<String, dynamic>;
      final props = decoded['props'] as Map<String, dynamic>? ?? {};
      final chapter = props['chapter'] as Map<String, dynamic>?;
      if (chapter == null) return null;

      final imgs = List<Map<String, dynamic>>.from(
        (chapter['images'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>(),
      )..sort((a, b) => ((a['order'] as num?) ?? 0).compareTo((b['order'] as num?) ?? 0));

      final pages = imgs
          .map((img) => _normalizeUrl(
                (img['image_path'] ?? img['url'])?.toString(),
              ))
          .where((u) => u.isNotEmpty)
          .toList();

      return ChapterPages(
        chapterId: chapterId,
        mangaId: mangaId,
        sourceId: config.id,
        title: chapter['title']?.toString() ?? 'Chapter',
        pages: pages,
      );
    } catch (_) {
      return null;
    }
  }
}

List<CustomSourceConfig> builtinCatalog() => const [
      CustomSourceConfig(
        id: 'mangadex',
        name: 'MangaDex',
        baseUrl: 'https://mangadex.org',
        langs: ['en', 'id'],
        description: 'Official MangaDex API (English & Indonesian)',
        preset: SitePreset.generic,
      ),
      CustomSourceConfig(
        id: 'komikindo',
        name: 'Komikindo',
        baseUrl: 'https://komikindo.ch',
        langs: ['id'],
        description: 'Komikindo Indonesian manga, manhwa & manhua',
        preset: SitePreset.generic,
        selectors: {
          'card': '.animepost',
          'link': '.animposx a, a',
          'title': '.tt h4, .tt, h4',
          'image': '.limit img, img',
          'chapter': '.adds .lsch a, .chapter',
          'chapterLink': '.lchx a, #chapter_list a',
          'pageImage': '#chimg-auh img, #readerarea img',
          'detailPath': 'komik',
        },
      ),
      CustomSourceConfig(
        id: 'komiku',
        name: 'Komiku',
        baseUrl: 'https://komiku.org',
        langs: ['id'],
        description: 'Komiku Indonesian manga, manhwa & manhua',
        preset: SitePreset.komiku,
      ),
      CustomSourceConfig(
        id: 'kiryuu',
        name: 'Kiryuu',
        baseUrl: 'https://kiryuu.net',
        langs: ['id'],
        description: 'Indonesian manga, manhwa & manhua',
        preset: SitePreset.inertia,
      ),
      CustomSourceConfig(
        id: 'komikcast',
        name: 'Komikcast',
        baseUrl: 'https://komikcast.info',
        langs: ['id'],
        description: 'Indonesian manga, manhwa & manhua',
        preset: SitePreset.inertia,
      ),
      CustomSourceConfig(
        id: 'keikomik',
        name: 'KeiKomik',
        baseUrl: 'https://keikomik.net',
        langs: ['id'],
        description: 'Indonesian manga & manhwa',
        preset: SitePreset.generic,
        selectors: {
          'card': "a[href*='/komik/']",
          'link': 'a',
          'title': 'h3, h4',
          'image': 'img',
          'detailPath': 'komik',
        },
      ),
      CustomSourceConfig(
        id: 'manhuaplus',
        name: 'ManhuaPlus',
        baseUrl: 'https://manhuaplus.com',
        langs: ['en'],
        description: 'English manhua & cultivation series',
        preset: SitePreset.madara,
      ),
      CustomSourceConfig(
        id: 'mangakakalot',
        name: 'MangaKakalot',
        baseUrl: 'https://www.mangakakalot.gg',
        langs: ['en'],
        description: 'English manga & manhwa aggregator',
        preset: SitePreset.generic,
      ),
      CustomSourceConfig(
        id: 'flamecomics',
        name: 'Flame Comics',
        baseUrl: 'https://flamecomics.xyz',
        langs: ['en'],
        description: 'English action manhwa & webtoons',
        preset: SitePreset.mangaStream,
      ),
      CustomSourceConfig(
        id: 'weebcentral',
        name: 'WeebCentral',
        baseUrl: 'https://weebcentral.com',
        langs: ['en'],
        description: 'English manga & manhwa library',
        preset: SitePreset.generic,
      ),
    ];
