import 'dart:convert';
import 'package:html/parser.dart' as html_parser;

import '../models/manga.dart';
import 'compare.dart';
import 'http_client.dart';
import 'manga_source.dart';
import 'security.dart';
import 'webview_fetcher.dart';

enum SitePreset { restApi, htmxArchive, mangaStream, madara, inertia, generic }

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
    final preset = switch (presetStr) {
      'mangadex' || 'restApi' => SitePreset.restApi,
      'komiku' || 'htmxArchive' => SitePreset.htmxArchive,
      _ => SitePreset.values.firstWhere(
          (p) => p.name == presetStr,
          orElse: () => SitePreset.generic,
        ),
    };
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
    final preset = switch (presetStr) {
      'mangadex' || 'restApi' => SitePreset.restApi,
      'komiku' || 'htmxArchive' => SitePreset.htmxArchive,
      _ => SitePreset.values.firstWhere(
          (p) => p.name == presetStr,
          orElse: () => SitePreset.generic,
        ),
    };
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
  if (html.contains('bgei') ||
      html.contains('Daftar_Chapter') ||
      html.contains('hx-get=')) {
    return SitePreset.htmxArchive;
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

  final pathSegs = Uri.tryParse(url)?.pathSegments ?? const [];
  if (pathSegs.isNotEmpty) {
    final firstSeg = pathSegs.first.toLowerCase();
    if (firstSeg == 'id') idScore += 6;
    if (firstSeg == 'en') enScore += 6;
  }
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

Future<String?> _probeV1ListApiFromHtml(String html, String baseUrl) async {
  final scriptMatches = RegExp(
    r'''<script[^>]+src=["']([^"']+\.js[^"']*)["']''',
    caseSensitive: false,
  ).allMatches(html);
  for (final m in scriptMatches.take(3)) {
    final rawSrc = m.group(1) ?? '';
    if (rawSrc.isEmpty) continue;
    final scriptUrl = rawSrc.startsWith('http')
        ? rawSrc
        : rawSrc.startsWith('/')
            ? '$baseUrl$rawSrc'
            : '$baseUrl/$rawSrc';
    try {
      final scriptUri = SecurityGuard.validateExternalUrl(scriptUrl);
      final jsRes = await AppHttpClient.instance.client
          .get(scriptUri)
          .timeout(const Duration(seconds: 10));
      if (jsRes.statusCode != 200) continue;
      final jsBody = utf8.decode(jsRes.bodyBytes, allowMalformed: true);
      final apiCandidates = RegExp(r'https://[a-zA-Z0-9.-]+/v[12]\b')
          .allMatches(jsBody)
          .map((e) => e.group(0)!)
          .toSet();
      for (final candidate in apiCandidates) {
        try {
          final probeUri = SecurityGuard.validateExternalUrl(
            '$candidate/manga/list?page=1&page_size=1',
          );
          final probeRes = await AppHttpClient.instance.client
              .get(probeUri, headers: {'Origin': baseUrl, 'Referer': '$baseUrl/'})
              .timeout(const Duration(seconds: 5));
          if (probeRes.statusCode == 200) {
            final decoded = jsonDecode(probeRes.body);
            if (decoded is Map<String, dynamic> &&
                decoded['data'] is List &&
                (decoded['data'] as List).isNotEmpty &&
                (decoded['data'] as List).first is Map &&
                ((decoded['data'] as List).first as Map).containsKey('manga_id')) {
              return candidate;
            }
          }
        } catch (_) {}
      }
    } catch (_) {}
  }
  return null;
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
  final cleanPath = parsed.path.replaceAll(RegExp(r'^/+|/+$'), '');
  final fetchUrl = cleanPath.isNotEmpty ? '$baseUrl/$cleanPath/' : baseUrl;

  String html = '';
  try {
    final cookie = await WebViewFetcher.instance.getCookiesForUrl(fetchUrl);
    final res = await AppHttpClient.instance.client.get(
      Uri.parse(fetchUrl),
      headers: {
        'User-Agent': WebViewFetcher.sharedUserAgent,
        if (cookie.isNotEmpty) 'Cookie': cookie,
      },
    ).timeout(const Duration(seconds: 15));
    if (res.statusCode == 200) {
      html = utf8.decode(res.bodyBytes, allowMalformed: true);
      if (!html.contains('<a ') && WebViewFetcher.instance.isSupported) {
        final rendered =
            await WebViewFetcher.instance.fetchRenderedHtml(fetchUrl);
        if (rendered != null && rendered.isNotEmpty) html = rendered;
      }
    } else if (WebViewFetcher.instance.isSupported) {
      html = await WebViewFetcher.instance.fetchRenderedHtml(fetchUrl) ?? '';
    }
  } catch (_) {
    if (WebViewFetcher.instance.isSupported) {
      html = await WebViewFetcher.instance.fetchRenderedHtml(fetchUrl) ?? '';
    }
  }

  var preset = detectSitePreset(html, fetchUrl);
  final hostClean = parsed.host.replaceFirst('www.', '');
  var selectors = <String, String>{};
  if (cleanPath.isNotEmpty) {
    selectors['latestPath'] = cleanPath;
  }
  if (preset == SitePreset.generic && !html.contains('<a ')) {
    final v1Api = await _probeV1ListApiFromHtml(html, baseUrl);
    if (v1Api != null) {
      preset = SitePreset.restApi;
      selectors['apiBase'] = v1Api;
      selectors['apiFormat'] = 'v1List';
    }
  }
  if (preset == SitePreset.generic &&
      !html.contains('<a ') &&
      hostClean.isNotEmpty) {
    try {
      final probe = await AppHttpClient.instance.client
          .get(Uri.parse('https://api.$hostClean/manga?limit=1'))
          .timeout(const Duration(seconds: 4));
      if (probe.statusCode == 200) {
        final decoded = jsonDecode(probe.body);
        if (decoded is Map<String, dynamic> && decoded['data'] is List) {
          preset = SitePreset.restApi;
        }
      }
    } catch (_) {}
  }
  final detectedLangs =
      (langs != null && langs.isNotEmpty) ? langs : detectSiteLangs(html, fetchUrl);
  final pathSlug = cleanPath.isNotEmpty
      ? '-${cleanPath.replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '-').toLowerCase()}'
      : '';
  final id = '${hostClean.replaceAll('.', '-').toLowerCase()}$pathSlug';
  final defaultName = cleanPath.isNotEmpty
      ? '$hostClean (${cleanPath.toUpperCase()})'
      : hostClean;

  return CustomSourceConfig(
    id: id,
    name: (name != null && name.trim().isNotEmpty) ? name.trim() : defaultName,
    baseUrl: baseUrl,
    langs: detectedLangs,
    description: 'Custom site (${preset.name} layout)',
    preset: preset,
    selectors: selectors,
  );
}

class CustomSiteSource extends MangaSource {
  final CustomSourceConfig config;
  static const Duration _timeout = Duration(seconds: 15);
  static const String _ua = WebViewFetcher.sharedUserAgent;
  String _cachedCookie = '';
  String? _discoveredV1ApiBase;
  bool _probedV1Api = false;

  CustomSiteSource(this.config);

  bool get _isV1ListApi =>
      config.selectors['apiFormat'] == 'v1List' ||
      _discoveredV1ApiBase != null;

  String get _v1ApiOrigin =>
      _discoveredV1ApiBase ??
      (config.selectors['apiBase'] ?? _apiOrigin).replaceAll(RegExp(r'/+$'), '');

  @override
  void clearCachedCookies() {
    _cachedCookie = '';
  }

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

  String get _hostClean {
    final host = Uri.tryParse(_base)?.host ?? '';
    return host.replaceFirst(RegExp(r'^www\.'), '');
  }

  String get _apiOrigin {
    final custom = config.selectors['apiBase'];
    if (custom != null && custom.isNotEmpty) {
      return custom.replaceAll(RegExp(r'/+$'), '');
    }
    return _hostClean.isNotEmpty ? 'https://api.$_hostClean' : _base;
  }

  String get _mdApiBase => _apiOrigin;

  String get _mdCoverBase {
    final custom = config.selectors['coverBase'];
    if (custom != null && custom.isNotEmpty) {
      return custom.replaceAll(RegExp(r'/+$'), '');
    }
    return _hostClean.isNotEmpty
        ? 'https://uploads.$_hostClean/covers'
        : '$_base/covers';
  }

  int _foregroundRequests = 0;
  final Map<String, int> _detailFetchGen = {};
  final Map<String, String> _resolvedDetailUrls = {};

  @override
  Map<String, String> get imageHeaders => config.preset == SitePreset.restApi
      ? {
          'Referer': '$_base/',
          'User-Agent': 'KomaReader/1.0',
        }
      : {
          'Referer': '$_base/',
          'User-Agent': _ua,
          if (_cachedCookie.isNotEmpty) 'Cookie': _cachedCookie,
        };

  static const String _desktopUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';

  Future<String> _fetchHtml(
    String url, {
    bool allowWebView = true,
    bool useCachedCookieOnly = false,
  }) async {
    final uri = SecurityGuard.validateExternalUrl(url);
    final cookie = useCachedCookieOnly
        ? _cachedCookie
        : await WebViewFetcher.instance.getCookiesForUrl(url);
    if (cookie.isNotEmpty) _cachedCookie = cookie;
    final headers = {
      ...imageHeaders,
      'Accept':
          'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
      'Accept-Language': 'id-ID,id;q=0.9,en-US;q=0.8,en;q=0.7',
      if (cookie.isNotEmpty) 'Cookie': cookie,
    };
    var skipWebView = false;
    try {
      var res = await AppHttpClient.instance.client
          .get(uri, headers: headers)
          .timeout(_timeout);
      if (res.statusCode == 403) {
        res = await AppHttpClient.instance.client
            .get(uri, headers: {...headers, 'User-Agent': _desktopUa})
            .timeout(_timeout);
      }
      if (res.statusCode == 200) {
        return utf8.decode(res.bodyBytes, allowMalformed: true);
      }
      if (res.statusCode == 404) {
        skipWebView = true;
      }
      if (allowWebView &&
          (res.statusCode == 403 || res.statusCode == 503) &&
          WebViewFetcher.instance.isSupported) {
        final rendered = await WebViewFetcher.instance.fetchRenderedHtml(url);
        if (rendered != null && rendered.isNotEmpty) return rendered;
      }
      throw Exception('${config.name} HTTP ${res.statusCode}');
    } catch (e) {
      if (!skipWebView && allowWebView && WebViewFetcher.instance.isSupported) {
        final rendered = await WebViewFetcher.instance.fetchRenderedHtml(url);
        if (rendered != null && rendered.isNotEmpty) return rendered;
      }
      rethrow;
    }
  }

  String _normalizeUrl(String? url) {
    if (url == null || url.isEmpty) return '';
    final normalized = url.trim().replaceAll(' ', '%20');
    if (normalized.startsWith('//')) return 'https:$normalized';
    if (normalized.startsWith('/')) return '$_base$normalized';
    return normalized;
  }

  bool _isNavOrAd(dynamic el) {
    var cur = el.parent;
    while (cur != null) {
      final tag = (cur.localName ?? '').toString().toLowerCase();
      if (tag == 'nav' ||
          tag == 'header' ||
          tag == 'footer' ||
          tag == 'aside') {
        return true;
      }
      final cls = (cur.attributes['class'] ?? '').toString().toLowerCase();
      final id = (cur.attributes['id'] ?? '').toString().toLowerCase();
      if (cls.contains('sidebar') ||
          id.contains('sidebar') ||
          cls.contains('code-block') ||
          cls.contains('advertisement') ||
          RegExp(r'(?:^|\s)ads?(?:\s|$|-)').hasMatch(cls)) {
        return true;
      }
      cur = cur.parent;
    }
    return false;
  }

  bool _isSameHostOrRelative(String href) {
    if (href.isEmpty || href.startsWith('#')) return false;
    if (href.startsWith('/')) return true;
    final uri = Uri.tryParse(href);
    final baseUri = Uri.tryParse(_base);
    if (uri == null || baseUri == null || !uri.hasScheme) return false;
    final h1 = uri.host.replaceFirst('www.', '').toLowerCase();
    final h2 = baseUri.host.replaceFirst('www.', '').toLowerCase();
    return h1 == h2;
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
    final path = (uri != null ? uri.path : href.trim())
        .replaceAll(RegExp(r'^/+|/+$'), '');
    if (uri != null && uri.queryParameters.containsKey('episode_no')) {
      return '$path?${uri.query}';
    }
    return path;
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
      case SitePreset.htmxArchive:
        cardSel = '.bge, article.ls2, .ls4';
        linkSel = '.kan a, .bgei a, .ls2v a, .ls2j h3 a, a';
        titleSel = '.kan h3, .ls2j h3 a, h3, h4';
        imgSel = '.bgei img, .ls2v img, img';
        chSel = '.new1 a, .ls2l';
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
      case SitePreset.restApi:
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
      final chEls = card.querySelectorAll(chSel);
      var rawLatestCh = config.preset == SitePreset.htmxArchive
          ? (chEls.isNotEmpty ? chEls.last.text.trim() : null)
          : (chEls.isNotEmpty ? chEls.first.text.trim() : null);
      if (rawLatestCh == null || rawLatestCh.isEmpty) {
        final fallbackEl = card.querySelector(
          'a[href*="chapter"], a[href*="/ch-"], .lsch a, .adds a, .epxs',
        );
        rawLatestCh = fallbackEl?.text.trim();
      }
      if (rawLatestCh == null || rawLatestCh.isEmpty) {
        final chRegex = RegExp(
          r'\b(?:Ch(?:apter)?|Ep(?:isode)?)\.?\s*\d+(?:\.\d+)?\b',
          caseSensitive: false,
        );
        var m = chRegex.firstMatch(card.text);
        if (m == null) {
          final p = card.parent;
          final pText = p?.text ?? '';
          if (p != null &&
              pText.length < 800 &&
              p.querySelectorAll(linkSel).length <= 2) {
            m = chRegex.firstMatch(pText);
          }
        }
        if (m == null) {
          final gp = card.parent?.parent;
          final gpText = gp?.text ?? '';
          if (gp != null &&
              gpText.length < 800 &&
              gp.querySelectorAll(linkSel).length <= 2) {
            m = chRegex.firstMatch(gpText);
          }
        }
        rawLatestCh = m?.group(0)?.trim();
      }
      final latestCh = rawLatestCh
          ?.replaceFirst(
            RegExp(r'^(?:Terbaru|Latest|Awal)\s*:\s*', caseSensitive: false),
            '',
          )
          .trim();
      var mangaType = 'Unknown';
      var genres = const <String>[];
      if (config.preset == SitePreset.htmxArchive) {
        final typeText =
            card.querySelector('.tpe1_inf b, .tpe1_inf, .ls2t')?.text ?? '';
        final lowerType = typeText.toLowerCase();
        if (lowerType.contains('manhwa')) {
          mangaType = 'Manhwa';
        } else if (lowerType.contains('manhua')) {
          mangaType = 'Manhua';
        } else if (lowerType.contains('manga')) {
          mangaType = 'Manga';
        }
        final rawGenreText = card.querySelector('.ls2t')?.text.trim() ?? '';
        final tpeInfText = card.querySelector('.tpe1_inf')?.text.trim() ?? '';
        final genreSource = rawGenreText.isNotEmpty
            ? rawGenreText
            : tpeInfText
                .replaceFirst(
                  RegExp(r'^(?:Manga|Manhwa|Manhua)\s*', caseSensitive: false),
                  '',
                )
                .trim();
        genres = genreSource
            .split(RegExp(r'[,/•]'))
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
      } else {
        genres = card
            .querySelectorAll('.genres a, .mgen a, .genre a, .mg_genres a, .tags a')
            .map((e) => e.text.trim())
            .where((s) => s.isNotEmpty)
            .toList();
      }

      results.add(
        MangaSummary(
          id: id,
          sourceId: config.id,
          sourceName: config.name,
          title: title,
          coverUrl: coverUrl,
          latestChapter: (latestCh != null && latestCh.isNotEmpty) ? latestCh : null,
          chapterNumber: parseChapterNumber(latestCh),
          mangaType: mangaType,
          langs: config.langs,
          genres: genres,
        ),
      );
    }
    if (smartCards != null && smartCards.length > results.length) {
      return smartCards;
    }
    if (results.isEmpty) {
      final fallback = smartCards ?? _parseSmartGenericCards(doc);
      if (fallback.isNotEmpty) return fallback;
      return _parseChapterIndexCards(doc);
    }
    return results;
  }

  /// Fallback for sites that list `/chapter/...` links directly on the page
  /// without cover-image manga cards (e.g. chapter-feed sites).
  List<MangaSummary> _parseChapterIndexCards(dynamic doc) {
    const ctaWords = {
      'view all',
      'view all chapters',
      'all chapters',
      'read',
      'read more',
      'read now',
      'chapters',
    };
    final navSeries = <String, String>{};
    for (final a in doc.querySelectorAll('a[href*="/manga/"], a[href*="/series/"]')) {
      final href = (a.attributes['href'] ?? '').toString().trim();
      if (!_isSameHostOrRelative(href)) continue;
      final id = _slug(href);
      final t = a.text.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
      if (id.isEmpty || t.isEmpty || ctaWords.contains(t.toLowerCase())) {
        continue;
      }
      navSeries.putIfAbsent(id, () => t);
    }

    final grouped = <String, MangaSummary>{};
    for (final a in doc.querySelectorAll('a[href*="/chapter/"], a[href*="-chapter-"]')) {
      final href = (a.attributes['href'] ?? '').toString().trim();
      if (!_isSameHostOrRelative(href) || _isNavOrAd(a)) continue;
      final chPath = _chapterPath(href);
      if (chPath.isEmpty) continue;
      final seriesKey = chPath
          .replaceFirst(RegExp(r'^chapter/'), '')
          .replaceFirst(RegExp(r'-chapter-\d+.*$', caseSensitive: false), '');
      if (seriesKey.isEmpty) continue;
      final chNum = parseChapterNumber(chPath);
      final prev = grouped[seriesKey];
      if (prev != null && prev.chapterNumber >= chNum) continue;

      final rawText = a.text.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
      final fromChapterText = rawText
          .replaceFirst(
            RegExp(r'\s*(?:chapter|ch)\.?\s*\d+.*$', caseSensitive: false),
            '',
          )
          .trim();
      final matchedTitle = (fromChapterText.isNotEmpty &&
              !ctaWords.contains(fromChapterText.toLowerCase()))
          ? fromChapterText
          : navSeries[seriesKey];
      final title = (matchedTitle != null && matchedTitle.isNotEmpty)
          ? matchedTitle
          : seriesKey
              .split('-')
              .where((w) => w.isNotEmpty)
              .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
              .join(' ');
      final id = navSeries.containsKey(seriesKey) ? 'manga/$seriesKey' : chPath;
      grouped[seriesKey] = MangaSummary(
        id: id,
        sourceId: config.id,
        sourceName: config.name,
        title: title,
        coverUrl: '',
        latestChapter: chNum > 0
            ? 'Chapter ${chNum == chNum.roundToDouble() ? chNum.toInt() : chNum}'
            : null,
        chapterNumber: chNum,
        mangaType: 'Manga',
        langs: config.langs,
      );
    }
    return grouped.values.toList();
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

      final img = a.querySelector('img') ??
          a.parent?.querySelector('img') ??
          a.parent?.parent?.querySelector('img');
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
        final anchorText = a.text.toString().trim();
        if (anchorText.isNotEmpty &&
            !ignoredTitles.contains(anchorText.toLowerCase())) {
          title = anchorText;
        }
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

      final chRegex = RegExp(
        r'\b(?:(?:Ch(?:apter)?|Ep(?:isode)?)\.?\s*\d+(?:\.\d+)?)\b',
        caseSensitive: false,
      );
      var chMatch = chRegex.firstMatch(a.text);
      if (chMatch == null) {
        final p = a.parent;
        final pText = p?.text ?? '';
        if (p != null && pText.length < 800) {
          chMatch = chRegex.firstMatch(pText);
        }
      }
      if (chMatch == null) {
        final gp = a.parent?.parent;
        final gpText = gp?.text ?? '';
        if (gp != null && gpText.length < 800) {
          chMatch = chRegex.firstMatch(gpText);
        }
      }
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

  List<MangaSummary> _parseSingleMangaFallback(String body) {
    final doc = html_parser.parse(body);
    final chapterHrefPattern =
        RegExp(r'(?:chapter|ch)[-_]?\d+', caseSensitive: false);
    final chapterTextPattern = RegExp(
      r'^(?:ch(?:apter)?\.?\s*\d+|ep(?:isode)?\.?\s*\d+)',
      caseSensitive: false,
    );

    double maxCh = 0;
    String? latestLabel;
    int chapterLinkCount = 0;

    for (final a in doc.querySelectorAll('a')) {
      final href = (a.attributes['href'] ?? '').trim();
      if (!_isSameHostOrRelative(href) || _isNavOrAd(a)) continue;
      final text = a.text.trim();
      if (!chapterHrefPattern.hasMatch(href) &&
          !chapterTextPattern.hasMatch(text)) {
        continue;
      }
      chapterLinkCount++;
      final slugMatch =
          RegExp(r'(?:chapter|ch)[-_](\d+(?:\.\d+)?)', caseSensitive: false)
              .firstMatch(href);
      final num = slugMatch != null
          ? (double.tryParse(slugMatch.group(1)!) ?? 0.0)
          : parseChapterNumber(text);
      if (num >= maxCh) {
        maxCh = num;
        latestLabel = text.isNotEmpty
            ? text
            : (num > 0
                ? 'Chapter ${num == num.roundToDouble() ? num.toInt() : num}'
                : null);
      }
    }

    if (chapterLinkCount == 0) return const [];

    var title = (doc
                .querySelector('meta[property="og:title"]')
                ?.attributes['content'] ??
            doc.querySelector('h1')?.text ??
            doc.querySelector('title')?.text ??
            config.name)
        .trim();
    title = title.split(RegExp(r'\s+[–—|]\s+')).first.trim();
    if (title.isEmpty) title = config.name;

    var coverUrl = _normalizeUrl(
      doc.querySelector('meta[property="og:image"]')?.attributes['content'],
    );
    if (coverUrl.isEmpty) {
      for (final img in doc.querySelectorAll('main img, article img, body img')) {
        if (_isNavOrAd(img)) continue;
        final src = _normalizeUrl(
          (img.attributes['data-src'] ??
                  img.attributes['data-lazy-src'] ??
                  img.attributes['src'])
              ?.toString(),
        );
        final lower = src.toLowerCase();
        if (src.isEmpty ||
            lower.contains('logo') ||
            lower.contains('icon') ||
            lower.contains('avatar') ||
            lower.endsWith('.gif') ||
            lower.endsWith('.svg')) {
          continue;
        }
        coverUrl = src;
        break;
      }
    }

    return [
      MangaSummary(
        id: '__site__',
        sourceId: config.id,
        sourceName: config.name,
        title: title,
        coverUrl: coverUrl,
        latestChapter: latestLabel,
        chapterNumber: maxCh,
        mangaType: 'Manga',
        langs: config.langs,
      ),
    ];
  }

  @override
  Future<List<MangaSummary>> getLatest(int page, List<String> langs) async {
    if (_isV1ListApi) {
      return _v1ListGetLatest(page, langs);
    }
    if (config.preset == SitePreset.restApi) {
      return _restApiGetLatest(page, langs);
    }
    final customLatest = config.selectors['latestPath'];
    final url = (customLatest != null && customLatest.isNotEmpty)
        ? (page <= 1 ? '$_base/$customLatest' : '$_base/$customLatest/page/$page/')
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
      if (cards.isNotEmpty) return cards;
      if (page <= 1) {
        if (url == _base && WebViewFetcher.instance.isSupported) {
          final rendered = await WebViewFetcher.instance.fetchRenderedHtml(url);
          if (rendered != null) {
            final wvCards = _parseCards(rendered);
            if (wvCards.isNotEmpty) return wvCards;
            final single = _parseSingleMangaFallback(rendered);
            if (single.isNotEmpty) return single;
          }
        }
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
    } catch (_) {}

    if (page > 1 && config.preset == SitePreset.generic) {
      try {
        final queryPageCards = _parseCards(await _fetchHtml('$_base/?page=$page'));
        if (queryPageCards.isNotEmpty) return queryPageCards;
      } catch (_) {}
      return const [];
    }

    if (WebViewFetcher.instance.isSupported) {
      final rendered = await WebViewFetcher.instance.fetchRenderedHtml(url);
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

  @override
  Future<List<MangaSummary>> search(
    String query,
    int page,
    List<String> langs,
  ) async {
    if (_isV1ListApi) {
      return _v1ListSearch(query, page, langs);
    }
    if (config.preset == SitePreset.restApi) {
      return _restApiSearch(query, page, langs);
    }
    final encoded = Uri.encodeQueryComponent(query);
    final customSearch = config.selectors['searchPath'];
    final url = (customSearch != null && customSearch.isNotEmpty)
        ? '$_base/${customSearch.replaceAll('{query}', encoded)}'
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
      } catch (_) {}
    }
    if (config.preset != SitePreset.inertia || page > 1) return const [];
    return _parseCards(await _fetchHtml(_base));
  }

  @override
  Future<MangaDetail> getMangaDetails(
    String mangaId,
    List<String> langs, {
    void Function(MangaDetail partial)? onChaptersUpdated,
  }) async {
    if (_isV1ListApi) {
      return _v1ListGetDetails(mangaId, langs);
    }
    if (config.preset == SitePreset.restApi) {
      return _restApiGetDetails(mangaId, langs);
    }
    final clean = mangaId.replaceAll(RegExp(r'^/+|/+$'), '');
    final detailPath = config.selectors['detailPath'];
    final candidates = clean == '__site__'
        ? <String>[_base]
        : <String>[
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
    String? loadedDetailUrl;
    Object? lastErr;
    for (final url in candidates.toSet()) {
      try {
        body = await _fetchHtml(url);
        loadedDetailUrl = url;
        _resolvedDetailUrls[clean] = url;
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

    const ignoredDetailTitles = {
      'komik',
      'manga',
      'manhwa',
      'manhua',
      'home',
      'menu',
      'search',
    };
    var titleRaw = '';
    for (final sel in const [
      '.entry-title',
      '#Judul h1',
      '.infox h1',
      '.post-title h1',
      'main h1',
      'article h1',
      'h1',
    ]) {
      for (final el in doc.querySelectorAll(sel)) {
        final t = el.text.trim();
        if (t.isNotEmpty &&
            !ignoredDetailTitles.contains(t.toLowerCase()) &&
            t.toLowerCase() != config.name.toLowerCase()) {
          titleRaw = t;
          break;
        }
      }
      if (titleRaw.isNotEmpty) break;
    }
    if (titleRaw.isEmpty) {
      titleRaw =
          (doc.querySelector('.info .subj, .detail_header .subj')?.text.trim() ??
              '');
    }
    if (titleRaw.isEmpty) {
      titleRaw = (doc
                  .querySelector('meta[property="og:title"]')
                  ?.attributes['content']
                  ?.split(RegExp(r'\s+[–—|]\s+'))
                  .first
                  .trim() ??
              doc
                  .querySelector('title')
                  ?.text
                  .split(RegExp(r'\s+[–—|-]\s+'))
                  .first
                  .trim() ??
              clean);
    }
    final title = titleRaw
        .replaceFirst(
          RegExp(r'^(?:Baca\s+)?(?:Komik|Manga|Manhwa|Manhua)\s+', caseSensitive: false),
          '',
        )
        .trim();

    final img = doc.querySelector(
      '.thumb img, .summary_image img, .ims img, img[alt*="poster"], img[alt*="Poster"], img[alt*="cover"], img[alt*="Cover"]',
    );
    var coverUrl = _normalizeUrl(
      img?.attributes['data-src'] ??
          img?.attributes['data-lazy-src'] ??
          img?.attributes['src'],
    );
    if (coverUrl.isEmpty) {
      coverUrl = _normalizeUrl(
        doc.querySelector('meta[property="og:image"]')?.attributes['content'],
      );
    }
    if (coverUrl.isEmpty) {
      for (final candidate
          in doc.querySelectorAll('main img, article img, body img')) {
        if (_isNavOrAd(candidate)) continue;
        final src = _normalizeUrl(
          (candidate.attributes['data-src'] ??
                  candidate.attributes['data-lazy-src'] ??
                  candidate.attributes['src'])
              ?.toString(),
        );
        final lower = src.toLowerCase();
        if (src.isEmpty ||
            lower.contains('logo') ||
            lower.contains('icon') ||
            lower.contains('avatar') ||
            lower.endsWith('.gif') ||
            lower.endsWith('.svg')) {
          continue;
        }
        coverUrl = src;
        break;
      }
    }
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

    void extractChaptersFromDoc(dynamic targetDoc) {
      for (final a in targetDoc.querySelectorAll(chapterSelector)) {
        final href = (a.attributes['href'] ?? '').trim();
        if (!_isSameHostOrRelative(href) || _isNavOrAd(a)) continue;
        final chId = _chapterPath(href);
        if (chId.isEmpty) continue;
        final epNoMatch =
            RegExp(r'[?&]episode_no=(\d+)', caseSensitive: false)
                .firstMatch(chId);
        // Skip CTA buttons like "Baca Episode 1" / "Lanjutkan Membaca" outside #_listUl
        // so the real episode row (e.g. PROLOG) is not shadowed by seen.add(chId).
        if (epNoMatch != null &&
            a.querySelector('.subj, .tx') == null &&
            a.parent?.localName != 'li') {
          continue;
        }
        final lowerAnchor =
            a.text.toString().replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();
        if (lowerAnchor == 'first chapter' ||
            lowerAnchor == 'read first' ||
            lowerAnchor == 'start reading' ||
            lowerAnchor == 'continue reading' ||
            lowerAnchor == 'read now') {
          continue;
        }
        if (!seen.add(chId)) continue;
        final slugMatch = epNoMatch ??
            RegExp(
              r'(?:chapter|ch|ep|episode)[-_/\s](\d+(?:\.\d+)?)',
              caseSensitive: false,
            ).firstMatch(chId);
        final relPattern = RegExp(
          r'(\d+\s*(?:(?:hari|minggu|bulan|tahun|jam|menit|detik)\s*yang\s*lalu|(?:day|week|month|year|hour|minute)s?\s*ago))',
          caseSensitive: false,
        );
        String? leafRel;
        String? leafTitle;
        for (final child in a.querySelectorAll('div, span, time, p')) {
          if (child.children.isNotEmpty) continue;
          final txt = child.text.toString().trim();
          if (txt.isEmpty) continue;
          final m = relPattern.firstMatch(txt);
          if (m != null && leafRel == null) {
            leafRel = m.group(1)?.trim();
          } else if (leafTitle == null &&
              !RegExp(r'^\d+$').hasMatch(txt)) {
            leafTitle = txt;
          }
        }
        final rawText = a.text.trim();
        final relMatch = leafRel != null ? null : relPattern.firstMatch(rawText);

        final cleanTitle = leafTitle ??
            rawText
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

        String? releasedAt = leafRel ?? relMatch?.group(1)?.trim();
        if (releasedAt == null || releasedAt.isEmpty) {
          final row = a.parent;
          final container = (row != null &&
                  (row.localName == 'td' ||
                      row.localName == 'span' ||
                      row.localName == 'div'))
              ? (row.parent ?? row)
              : row;
          final dateText = container
              ?.querySelector(
                '.chapterdate, .chapter-release-date, td.tanggalseries, .date, time',
              )
              ?.text
              .trim();
          if (dateText != null && dateText.isNotEmpty) {
            releasedAt = dateText;
          } else if (container != null) {
            final containerText = container.text.trim();
            final dateMatch = RegExp(
              r'\b(?:\d{4}-\d{2}-\d{2}|\d{1,2}[/-]\d{1,2}[/-]\d{2,4}|\d+\s*(?:hari|minggu|bulan|tahun)\s*yang\s*lalu|\d+\s*(?:day|week|month|year)s?\s*ago|(?:Jan|Feb|Mar|Apr|Mei|May|Jun|Jul|Agu|Aug|Sep|Okt|Oct|Nov|Des|Dec)[a-z]*\s+\d{1,2},?\s+\d{4}|\d{1,2}\s+(?:Jan|Feb|Mar|Apr|Mei|May|Jun|Jul|Agu|Aug|Sep|Okt|Oct|Nov|Des|Dec)[a-z]*\s+\d{4})\b',
              caseSensitive: false,
            ).firstMatch(containerText);
            if (dateMatch != null) {
              releasedAt = dateMatch.group(0)?.trim();
            }
          }
        }

        final matchedNumStr = slugMatch?.group(1);
        final num = matchedNumStr != null
            ? (double.tryParse(matchedNumStr) ?? 0.0)
            : parseChapterNumber(cleanTitle);
        final number = num > 0
            ? (num == num.roundToDouble()
                ? num.toInt().toString()
                : num.toString())
            : (cleanTitle.isNotEmpty ? cleanTitle : chId);
        var chapterTitle = 'Chapter $number';
        if (epNoMatch != null) {
          final subj = a
                  .querySelector('.subj, .tx')
                  ?.text
                  .replaceFirst(RegExp(r'^UP\s+', caseSensitive: false), '')
                  .trim() ??
              '';
          if (subj.isNotEmpty) {
            chapterTitle = subj;
          } else if (cleanTitle.isNotEmpty) {
            chapterTitle =
                cleanTitle.split(RegExp(r'\s{2,}|\n')).first.trim();
          }
        }
        chapters.add(
          ChapterSummary(
            id: chId,
            number: number,
            title: chapterTitle,
            releasedAt:
                (releasedAt != null && releasedAt.isNotEmpty) ? releasedAt : null,
            lang: config.langs.isNotEmpty ? config.langs.first : null,
          ),
        );
      }
    }

    extractChaptersFromDoc(doc);

    void sortChapters() {
      chapters.sort((a, b) {
        final na = double.tryParse(a.number) ?? -1;
        final nb = double.tryParse(b.number) ?? -1;
        return nb.compareTo(na);
      });
    }

    sortChapters();

    MangaDetail buildDetail() => MangaDetail(
          id: clean,
          sourceId: config.id,
          sourceName: config.name,
          title: title.isNotEmpty ? title : clean,
          coverUrl: coverUrl,
          mangaType: 'Unknown',
          description: desc,
          genres: genres,
          chapters: List<ChapterSummary>.from(chapters),
        );

    // When .paginate is present and caller supports live updates, return page 1
    // immediately and fetch the remaining pages via a shared work-stealing queue
    // ordered from both ends (newest + earliest) so Chapter 1 and recent
    // chapters appear first without idle workers or UI rebuild thrashing.
    if (onChaptersUpdated != null &&
        loadedDetailUrl != null &&
        clean.contains('title_no=') &&
        doc.querySelector('.paginate a[href*="page="]') != null) {
      final maxNum = chapters
          .map((c) => double.tryParse(c.number) ?? 0)
          .fold<double>(0, (a, b) => a > b ? a : b);
      final estPages = maxNum > 10 ? (maxNum / 10).ceil().clamp(2, 100) : 40;
      final queue = <int>[];
      var lo = 2;
      var hi = estPages;
      while (lo <= hi) {
        queue.add(lo++);
        if (lo <= hi) queue.add(hi--);
      }

      final sep = loadedDetailUrl.contains('?') ? '&' : '?';
      Future<String?> fetchPage(int p, {bool allowWebView = false}) async {
        final pageUrl = '$loadedDetailUrl${sep}page=$p';
        final attempts = allowWebView ? 1 : 2;
        final timeout = allowWebView
            ? const Duration(seconds: 15)
            : const Duration(seconds: 5);
        for (var attempt = 0; attempt < attempts; attempt++) {
          try {
            return await _fetchHtml(
              pageUrl,
              allowWebView: allowWebView,
              useCachedCookieOnly: !allowWebView,
            ).timeout(timeout);
          } catch (e) {
            if (e.toString().contains('HTTP 404')) return '';
            if (attempt < attempts - 1) {
              await Future<void>.delayed(const Duration(milliseconds: 300));
            }
          }
        }
        return null;
      }

      var lastNotify = DateTime.fromMillisecondsSinceEpoch(0);
      var dirty = false;
      void maybeNotify({bool force = false}) {
        if (!dirty && !force) return;
        final now = DateTime.now();
        if (!force && now.difference(lastNotify).inMilliseconds < 300) return;
        lastNotify = now;
        dirty = false;
        sortChapters();
        onChaptersUpdated(buildDetail());
      }

      Future<void> waitForForeground() async {
        while (_foregroundRequests > 0) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }

      final fetchGen = (_detailFetchGen[clean] ?? 0) + 1;
      _detailFetchGen[clean] = fetchGen;
      bool isCancelled() => _detailFetchGen[clean] != fetchGen;

      () async {
        var qIdx = 0;
        var httpSucceeded = 0;
        var httpFailed = 0;
        final failed = <int>[];
        Future<void> runWorker() async {
          while (qIdx < queue.length && !isCancelled()) {
            if (httpSucceeded == 0 && httpFailed >= 3) break;
            await waitForForeground();
            if (qIdx >= queue.length || isCancelled()) break;
            final p = queue[qIdx++];
            final pHtml = await fetchPage(p);
            if (isCancelled()) return;
            if (pHtml == null) {
              httpFailed++;
              failed.add(p);
              await Future<void>.delayed(const Duration(milliseconds: 400));
              continue;
            }
            httpSucceeded++;
            if (pHtml.isEmpty) continue;
            final before = chapters.length;
            extractChaptersFromDoc(html_parser.parse(pHtml));
            if (chapters.length > before) {
              dirty = true;
              maybeNotify();
            }
            await Future<void>.delayed(const Duration(milliseconds: 120));
          }
        }

        const workerCount = 2;
        await Future.wait(List.generate(workerCount, (_) => runWorker()));
        if (isCancelled()) return;
        if (httpSucceeded == 0 && qIdx < queue.length) {
          failed.addAll(queue.sublist(qIdx));
        }
        if (failed.isNotEmpty) {
          final useWebView = httpSucceeded == 0;
          await Future.delayed(Duration(milliseconds: useWebView ? 600 : 1500));
          if (isCancelled()) return;
          final retryQueue = useWebView
              ? failed.take(4).toList()
              : List<int>.from(failed);
          var rIdx = 0;
          Future<void> runRetryWorker() async {
            while (rIdx < retryQueue.length && !isCancelled()) {
              await waitForForeground();
              if (rIdx >= retryQueue.length || isCancelled()) break;
              final p = retryQueue[rIdx++];
              final pHtml = await fetchPage(p, allowWebView: useWebView);
              if (isCancelled()) return;
              if (pHtml != null && pHtml.isNotEmpty) {
                final before = chapters.length;
                extractChaptersFromDoc(html_parser.parse(pHtml));
                if (chapters.length > before) {
                  dirty = true;
                  maybeNotify();
                }
              }
              await Future<void>.delayed(const Duration(milliseconds: 250));
            }
          }

          await runRetryWorker();
        }
        if (!isCancelled()) maybeNotify(force: true);
      }();
    }

    return buildDetail();
  }

  @override
  Future<ChapterPages> getChapterPages(String chapterId, {String? mangaId}) async {
    _foregroundRequests++;
    try {
      return await _getChapterPagesImpl(chapterId, mangaId: mangaId);
    } finally {
      _foregroundRequests--;
    }
  }

  String resolveDetailUrl(String mangaId) {
    final clean = mangaId.replaceAll(RegExp(r'^/+|/+$'), '');
    final cached = _resolvedDetailUrls[clean];
    if (cached != null) return cached;
    if (clean.contains('title_no=')) return '$_base/$clean';
    final dp = config.selectors['detailPath'];
    if (dp != null && dp.isNotEmpty && !clean.startsWith('$dp/')) {
      return '$_base/$dp/$clean/';
    }
    if (clean.contains('/')) return '$_base/$clean/';
    return '$_base/manga/$clean/';
  }

  String resolveChapterUrl(String chapterId) {
    final clean = chapterId.replaceAll(RegExp(r'^/+|/+$'), '');
    if (clean.contains('?')) return '$_base/$clean';
    return '$_base/$clean/';
  }

  Future<ChapterPages> _getChapterPagesImpl(String chapterId, {String? mangaId}) async {
    if (_isV1ListApi) {
      return _v1ListGetChapterPages(chapterId, mangaId: mangaId);
    }
    if (config.preset == SitePreset.restApi) {
      return _restApiGetChapterPages(chapterId, mangaId: mangaId);
    }
    final clean = chapterId.replaceAll(RegExp(r'^/+|/+$'), '');
    final candidates = clean.contains('?')
        ? <String>['$_base/$clean']
        : <String>[
            '$_base/$clean/',
            '$_base/$clean',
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
        .where((img) {
          if (_isNavOrAd(img)) return false;
          final parent = img.parent;
          if (parent != null &&
              (parent.localName ?? '').toString().toLowerCase() == 'a') {
            final href = (parent.attributes['href'] ?? '').toString().trim();
            if (href.startsWith('http') && !_isSameHostOrRelative(href)) {
              return false;
            }
          }
          return true;
        })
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
        final rawDate =
            (ch['published_at'] ?? ch['created_at'] ?? ch['updated_at'])
                ?.toString()
                .trim();
        final releasedAt = (rawDate != null && rawDate.length >= 10)
            ? rawDate.substring(0, 10)
            : (rawDate != null && rawDate.isNotEmpty ? rawDate : null);
        chapters.add(
          ChapterSummary(
            id: 'manga/$slug/chapter/$numStr',
            number: numStr,
            title: ch['title']?.toString() ?? 'Chapter $numStr',
            releasedAt: releasedAt,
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

  static const int _mdPageSize = 24;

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
    );
  }

  Future<List<MangaSummary>> _restApiGetLatest(
    int page,
    List<String> langs,
  ) async {
    final offset = (page - 1).clamp(0, 1000) * _mdPageSize;
    final qs = _mdBuildQuery({
      'limit': _mdPageSize,
      'offset': offset,
      'order[latestUploadedChapter]': 'desc',
      'includes[]': ['cover_art'],
      'contentRating[]': ['safe', 'suggestive'],
      if (langs.isNotEmpty) 'availableTranslatedLanguage[]': langs,
    });
    final uri = SecurityGuard.validateExternalUrl('$_mdApiBase/manga?$qs');
    final res = await AppHttpClient.instance.client
        .get(uri, headers: imageHeaders)
        .timeout(_timeout);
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
        .timeout(_timeout);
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
          .timeout(_timeout),
      AppHttpClient.instance.client
          .get(feedUri, headers: imageHeaders)
          .timeout(_timeout),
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
          .timeout(_timeout),
      AppHttpClient.instance.client
          .get(chUri, headers: imageHeaders)
          .timeout(_timeout),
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
        'User-Agent': _ua,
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
      mangaType: formats.isNotEmpty ? formats.first : 'Unknown',
      langs: config.langs,
      genres: genres,
      altTitles: altTitles,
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
        .timeout(_timeout);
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
          .timeout(_timeout),
      AppHttpClient.instance.client
          .get(chUri, headers: _v1Headers)
          .timeout(_timeout),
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
      mangaType: formats.isNotEmpty ? formats.first : 'Unknown',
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
        .timeout(_timeout);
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
}


