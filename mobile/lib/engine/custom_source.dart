import 'dart:convert';
import 'package:html/parser.dart' as html_parser;

import '../models/manga.dart';
import '../services/app_logger.dart';
import '../services/local_db.dart';
import '../services/single_issue_service.dart';
import 'compare.dart';
import 'http_client.dart';
import 'manga_source.dart';
import 'security.dart';
import 'webview_fetcher.dart';

part 'custom_source_parsers.dart';
part 'custom_source_apis.dart';
part 'custom_source_transport.dart';
part 'custom_source_browse.dart';
enum SitePreset { restApi, htmxArchive, mangaStream, madara, inertia, generic }

class CustomSourceConfig {
  final String id;
  final String name;
  final String baseUrl;
  final List<String> langs;
  final String description;
  final SitePreset preset;
  final Map<String, String> selectors;
  final String? version;
  final String? iconUrl;

  const CustomSourceConfig({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.langs,
    required this.description,
    required this.preset,
    this.selectors = const {},
    this.version,
    this.iconUrl,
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
        'selectors_json': selectors.isEmpty ? null : jsonEncode(selectors),
        'version': version,
        'icon_url': iconUrl,
      };

  factory CustomSourceConfig.fromMap(Map<String, dynamic> map) {
    final rawPreset = map['preset'] as String? ?? 'generic';
    final parts = rawPreset.split('|');
    final presetStr = parts.first;
    final preset = switch (presetStr) {
      'restApi' => SitePreset.restApi,
      'htmxArchive' => SitePreset.htmxArchive,
      _ => SitePreset.values.firstWhere(
          (p) => p.name == presetStr,
          orElse: () => SitePreset.generic,
        ),
    };
    var parsedSelectors = <String, String>{};
    final rawSelectorsJson = map['selectors_json'] as String?;
    final selectorSource = (rawSelectorsJson != null && rawSelectorsJson.isNotEmpty)
        ? rawSelectorsJson
        : (parts.length > 1 ? parts.sublist(1).join('|') : '');
    if (selectorSource.isNotEmpty) {
      try {
        final decoded = jsonDecode(selectorSource);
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
      version: map['version'] as String?,
      iconUrl: map['icon_url'] as String?,
    );
  }

  factory CustomSourceConfig.fromJson(Map<String, dynamic> json) {
    final presetStr = json['preset'] as String? ?? 'generic';
    final preset = switch (presetStr) {
      'restApi' => SitePreset.restApi,
      'htmxArchive' => SitePreset.htmxArchive,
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
      version: json['version'] as String?,
      iconUrl: json['icon_url'] as String?,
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
  final hostClean = parsed.host.replaceFirst('www.', '');

  // Preserve query-string URLs such as /?s=, /?page=2, or /?view=home&sort=latest
  var selectors = <String, String>{};
  String? latestPathValue;
  if (parsed.hasQuery) {
    const searchKeys = {'s', 'q', 'search', 'keyword', 'word', 'query'};
    final rawQuery = parsed.query;
    if (rawQuery.contains('{query}')) {
      selectors['searchPath'] =
          cleanPath.isNotEmpty ? '$cleanPath?$rawQuery' : '?$rawQuery';
    } else {
      final parts = rawQuery.split('&').where((p) => p.isNotEmpty).toList();
      final searchParts = <String>[];
      final browseParts = <String>[];
      var foundEmptySearch = false;
      for (final part in parts) {
        final eqIdx = part.indexOf('=');
        final key = eqIdx >= 0 ? part.substring(0, eqIdx) : part;
        final val = eqIdx >= 0 ? part.substring(eqIdx + 1) : '';
        if (val.isEmpty && searchKeys.contains(key.toLowerCase())) {
          foundEmptySearch = true;
          searchParts.add('$key={query}');
        } else {
          searchParts.add(part);
          browseParts.add(part);
        }
      }
      if (foundEmptySearch) {
        final sq = searchParts.join('&');
        selectors['searchPath'] =
            cleanPath.isNotEmpty ? '$cleanPath?$sq' : '?$sq';
      }
      if (browseParts.isNotEmpty) {
        final bq = browseParts.join('&');
        latestPathValue = cleanPath.isNotEmpty ? '$cleanPath?$bq' : '?$bq';
      } else if (cleanPath.isNotEmpty) {
        latestPathValue = cleanPath;
      }
    }
  } else if (cleanPath.isNotEmpty) {
    latestPathValue = cleanPath;
  }

  final fetchUrl = (latestPathValue != null && latestPathValue.isNotEmpty)
      ? (latestPathValue.contains('?')
          ? '$baseUrl/$latestPathValue'
          : '$baseUrl/$latestPathValue/')
      : baseUrl;

  if (hostClean == 'mangabaka.org' || hostClean == 'api.mangabaka.org') {
    return CustomSourceConfig(
      id: hostClean.replaceAll('.', '-').toLowerCase(),
      name: (name != null && name.trim().isNotEmpty) ? name.trim() : 'MangaBaka',
      baseUrl: 'https://mangabaka.org',
      langs: (langs != null && langs.isNotEmpty) ? langs : const ['en'],
      description: 'MangaBaka open metadata API',
      preset: SitePreset.restApi,
      selectors: const {
        'apiFormat': 'mangabaka',
        'apiBase': 'https://api.mangabaka.org',
      },
    );
  }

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
  if (latestPathValue != null && latestPathValue.isNotEmpty) {
    selectors['latestPath'] = latestPathValue;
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

  bool get _isMangaBakaApi => config.selectors['apiFormat'] == 'mangabaka';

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
  final Map<String, String> _discoveredSortUrls = {};
  final Map<String, String> _discoveredTypeUrls = {};
  String? _discoveredLatestPath;

  @override
  List<String> availableSortsFor(List<MangaSummary> items) {
    if (_isMangaBakaApi) {
      return <String>[
        'Default',
        if (items.any((m) => m.chapterNumber > 0)) 'Most Chapters',
      ];
    }
    if (config.preset == SitePreset.restApi || _isV1ListApi) {
      return <String>[
        'Default',
        'Last Updated',
        'Most Popular',
        if (items.any((m) => m.chapterNumber > 0)) 'Most Chapters',
      ];
    }
    return <String>[
      'Default',
      if (_discoveredSortUrls.containsKey('Last Updated') ||
          items.any((m) => m.latestChapter != null && m.latestChapter!.isNotEmpty))
        'Last Updated',
      if (items.any((m) => m.chapterNumber > 0)) 'Most Chapters',
      if (_discoveredSortUrls.containsKey('Most Popular')) 'Most Popular',
      if (_discoveredSortUrls.containsKey('A-Z')) 'A-Z',
    ];
  }

  @override
  bool hasServerSort(String sort) {
    if (sort == 'Default') return activeSort != 'Default';
    if (_discoveredSortUrls.containsKey(sort)) return true;
    if ((config.preset == SitePreset.restApi || _isV1ListApi) &&
        !_isMangaBakaApi &&
        (sort == 'Most Popular' || sort == 'Last Updated')) {
      return true;
    }
    return false;
  }

  @override
  bool hasServerType(String type) {
    if (type == 'All') return false;
    if (_discoveredTypeUrls.containsKey(type)) return true;
    if (config.preset == SitePreset.restApi || _isV1ListApi) {
      return true;
    }
    return false;
  }

  @override
  Map<String, String> get imageHeaders => config.preset == SitePreset.restApi
      ? {
          'Referer': '$_base/',
          'User-Agent': 'KomaReader/1.0',
          'Accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
        }
      : {
          'Referer': '$_base/',
          'User-Agent': _ua,
          'Accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
          if (_cachedCookie.isNotEmpty) 'Cookie': _cachedCookie,
        };

  static const String _desktopUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';

  @override
  Future<List<MangaSummary>> getLatest(int page, List<String> langs) =>
      _getLatestImpl(page, langs);

  @override
  Future<List<MangaSummary>> search(
    String query,
    int page,
    List<String> langs,
  ) =>
      _searchImpl(query, page, langs);

  @override
  Future<MangaDetail> getMangaDetails(
    String mangaId,
    List<String> langs, {
    void Function(MangaDetail partial)? onChaptersUpdated,
  }) async {
    if (_isV1ListApi) {
      return _v1ListGetDetails(mangaId, langs);
    }
    if (_isMangaBakaApi) {
      return _mangaBakaGetDetails(mangaId, langs);
    }
    if (config.preset == SitePreset.restApi) {
      return _restApiGetDetails(mangaId, langs);
    }
    final clean = mangaId.replaceAll(RegExp(r'^/+|/+$'), '');
    final detailPath = config.selectors['detailPath'];
    final extDetailUrl = _resolveExtensionTemplateUrl('detail', id: clean);
    final candidates = clean == '__site__'
        ? <String>[_base]
        : <String>[
            if (extDetailUrl != null) extDetailUrl,
            if (_resolvedDetailUrls[clean] != null) _resolvedDetailUrls[clean]!,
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
      if (!clean.contains('/')) ...[
        '$_base/$clean',
        '$_base/$clean/',
      ],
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
      } on CloudflareChallengeException {
        rethrow;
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
        if (_isNavOrAd(el)) continue;
        final t = el.text.replaceAll(RegExp(r'\s+'), ' ').trim();
        final tLower = t.toLowerCase();
        if (t.isNotEmpty &&
            !ignoredDetailTitles.contains(tLower) &&
            !tLower.contains('just a moment') &&
            !tLower.startsWith('404') &&
            tLower != config.name.toLowerCase()) {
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
                  ?.split(RegExp(r'\s+[–—|-]\s+'))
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
    var desc = config.selectors['synopsis'] != null
        ? (doc
                .querySelectorAll(config.selectors['synopsis']!)
                .map((e) => e.text.replaceAll(RegExp(r'\s+'), ' ').trim())
                .where((s) => s.isNotEmpty)
                .join('\n\n')
                .trim())
        : '';
    if (desc.isEmpty) {
      desc = _extractCleanSynopsis(doc);
    }
    final genreSelector = config.selectors['genres'] ??
        '.mgen a, .genres-content a, ul.genre li a, .genre a, .genres a, .tags a, .tag a, .theme a, .themes a, .genre-chip, .genre-list span, a[href*="/genre/"], a[href*="/genres/"], a[href*="/tag/"], a[href*="/tags/"], a[href*="/theme/"], a[href*="/themes/"], a[href*="genre="]';
    var genres = doc
        .querySelectorAll(genreSelector)
        .map((e) => e.text.trim())
        .where((s) => s.isNotEmpty && s.length < 40)
        .toSet()
        .toList();
    final initialDataDetailRaw =
        doc.querySelector('script#initial-data')?.text.trim() ?? '';
    final comixDetail = initialDataDetailRaw.isNotEmpty
        ? _parseComixInitialDataDetail(initialDataDetailRaw)
        : null;
    if (comixDetail != null) {
      if (desc == 'No synopsis available.' && comixDetail.synopsis.isNotEmpty) {
        desc = comixDetail.synopsis;
      }
      if (genres.isEmpty && comixDetail.genres.isNotEmpty) {
        genres = comixDetail.genres;
      }
      if (coverUrl.isEmpty && comixDetail.coverUrl.isNotEmpty) {
        coverUrl = comixDetail.coverUrl;
      }
    }
    if (genres.isEmpty) {
      genres = doc
          .querySelectorAll('span.whitespace-nowrap, .flex-wrap span')
          .map((e) => e.text.trim())
          .where((s) =>
              !s.startsWith('#') &&
              s.length >= 2 &&
              s.length < 36 &&
              !RegExp(r'^(?:\d+(?:\.\d+)?|chapter|ch\.|ongoing|completed|hiatus|safe|unknown|authors?:|artists?:|manga|manhwa|manhua|en|id|jp|kr|zh)$', caseSensitive: false).hasMatch(s) &&
              !RegExp(r'\d+\s*(?:d|h|m|w|y|day|hour|min|hari|jam)\s*ago', caseSensitive: false).hasMatch(s) &&
              !RegExp(r'[\u{1F1E6}-\u{1F1FF}]{2}', unicode: true).hasMatch(s))
          .toSet()
          .take(20)
          .toList();
    }

    final chapters = <ChapterSummary>[];
    final seen = <String>{};
    final chapterSelector = config.selectors['chapterLink'] ??
        "#chapterlist li a, #chapter_list a, .chapter_list a, .episodelist a, .listeps a, .eps_lst a, .eplister a, .bxcl a, .clstyle a, #daftar-chapter a, .eph-num a, .wp-manga-chapter a, #Daftar_Chapter td.judulseries a, .lchx a, .chapters a, .chapter-list a, .list-chapter a, a[href*='/chapter/'], a[href*='/chapter-'], a[href*='-chapter-'], a[href*='chapter-'], a[href*='/ch-'], a[href*='-ch-'], a[href*='/ch/'], a[href*='/baca/'], a[href*='/baca-'], a[href*='episode_no=']";

    void extractChaptersFromDoc(dynamic targetDoc, {String? langOverride}) {
      final canonicalRaw = (targetDoc
                  .querySelector('link[rel="canonical"]')
                  ?.attributes['href'] ??
              targetDoc
                  .querySelector('meta[property="og:url"]')
                  ?.attributes['content'] ??
              '')
          .toString()
          .trim();
      final canonicalHost = Uri.tryParse(canonicalRaw)
          ?.host
          .replaceFirst('www.', '')
          .toLowerCase();

      bool isAllowedChapterHref(String href) {
        if (_isSameHostOrRelative(href)) return true;
        if (canonicalHost == null || canonicalHost.isEmpty) return false;
        final uri = Uri.tryParse(href.trim());
        if (uri == null || !uri.hasScheme) return false;
        final h = uri.host.replaceFirst('www.', '').toLowerCase();
        return h == canonicalHost || h.endsWith('.$canonicalHost');
      }

      final cleanSlug =
          clean.split('/').where((s) => s.isNotEmpty).lastOrNull ?? clean;
      bool isInsideChapterContainer(dynamic el) {
        var cur = el.parent;
        while (cur != null) {
          final tag = (cur.localName ?? '').toString().toLowerCase();
          if (tag == 'body' || tag == 'html') break;
          final cls = (cur.attributes['class'] ?? '').toString().toLowerCase();
          final id = (cur.attributes['id'] ?? '').toString().toLowerCase();
          if (id == 'chapterlist' ||
              id == 'chapter_list' ||
              id == 'daftar_chapter' ||
              id == 'daftar-chapter' ||
              cls.contains('chapterlist') ||
              cls.contains('chapter_list') ||
              cls.contains('chapter-list') ||
              cls.contains('list-chapter') ||
              cls.contains('wp-manga-chapter') ||
              cls.contains('episodelist') ||
              cls.contains('listeps') ||
              cls.contains('eps_lst') ||
              cls.contains('eplister') ||
              cls.contains('lchx') ||
              cls.contains('chapters')) {
            return true;
          }
          cur = cur.parent;
        }
        return false;
      }

      for (final a in targetDoc.querySelectorAll(chapterSelector)) {
        final href = (a.attributes['href'] ?? '').trim();
        if (!isAllowedChapterHref(href) || _isNavOrAd(a)) continue;
        final chId = _chapterPath(href);
        if (chId.isEmpty) continue;
        // Skip chapter links belonging to a different comic (e.g. recommendation cards
        // whose title happens to contain "-ch-1-3" or "/chapter/").
        if (langOverride == null &&
            cleanSlug.isNotEmpty &&
            !isInsideChapterContainer(a) &&
            !chId.contains(cleanSlug) &&
            !clean.endsWith('/$chId')) {
          continue;
        }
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
              r'(?:chapter|ch|ep|episode)[-_/\s](\d+(?:\.\d+)?)(?=$|[^a-zA-Z0-9])',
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
            lang: langOverride ?? (config.langs.isNotEmpty ? config.langs.first : null),
          ),
        );
      }
    }

    extractChaptersFromDoc(doc);

    // Check if static HTML already has a dedicated single-issue reader link
    // before waiting on the slower WebView fallback (generic/gallery sites only).
    ChapterSummary? staticSingleIssue;
    if (chapters.isEmpty && config.preset == SitePreset.generic) {
      staticSingleIssue = SingleIssueService.instance.detectSingleIssueChapter(
        doc: doc,
        cleanMangaId: clean,
        loadedDetailUrl: loadedDetailUrl,
        baseUrl: _base,
        defaultLang: config.langs.isNotEmpty ? config.langs.first : null,
        pageImageSelector: config.selectors['pageImage'],
      );
      final currentDetailPath =
          loadedDetailUrl != null ? _chapterPath(loadedDetailUrl) : clean;
      if (staticSingleIssue != null &&
          staticSingleIssue.id != currentDetailPath) {
        chapters.add(staticSingleIssue);
      }
    }

    // SPA detail pages render chapters client-side.
    var effectiveDoc = doc;
    if (chapters.isEmpty &&
        loadedDetailUrl != null &&
        WebViewFetcher.instance.isSupported) {
      final rendered = await WebViewFetcher.instance.fetchRenderedHtml(
        loadedDetailUrl,
        timeout: const Duration(seconds: 10),
        maxContentWait: const Duration(seconds: 4),
        waitForChapters: true,
        priority: true,
      );
      if (rendered != null && rendered.isNotEmpty) {
        final wvDoc = html_parser.parse(rendered);
        effectiveDoc = wvDoc;
        extractChaptersFromDoc(wvDoc);
      }
    }

    // Multi-language source links (/source/<id> per translation with flag emojis)
    // hold the full chapter lists for each language.
    final sourceAnchors = doc.querySelectorAll('a[href*="/source/"]');
    if (sourceAnchors.isNotEmpty) {
      const flagToLang = <String, String>{
        '🇬🇧': 'en',
        '🇺🇸': 'en',
        '🇮🇩': 'id',
        '🇫🇷': 'fr',
        '🇪🇸': 'es',
        '🇲🇽': 'es',
        '🇯🇵': 'ja',
        '🇰🇷': 'ko',
        '🇨🇳': 'zh',
        '🇹🇼': 'zh',
        '🇧🇷': 'pt',
        '🇵🇹': 'pt',
        '🇷🇺': 'ru',
        '🇩🇪': 'de',
        '🇮🇹': 'it',
        '🇵🇱': 'pl',
        '🇹🇭': 'th',
        '🇻🇳': 'vi',
        '🇸🇦': 'ar',
        '🇹🇷': 'tr',
        '🇵🇭': 'tl',
      };
      final sourceEntries = <({String url, String? lang, int count})>[];
      final seenSrcUrls = <String>{};
      for (final a in sourceAnchors) {
        final href = (a.attributes['href'] ?? '').trim();
        final fullUrl = _normalizeUrl(href);
        if (fullUrl.isEmpty ||
            !_isSameHostOrRelative(href) ||
            !seenSrcUrls.add(fullUrl)) {
          continue;
        }
        final ctxText =
            '${a.parent?.text ?? ''} ${a.parent?.parent?.text ?? ''} ${a.parent?.parent?.parent?.text ?? ''}';
        String? detectedLang;
        for (final entry in flagToLang.entries) {
          if (ctxText.contains(entry.key)) {
            detectedLang = entry.value;
            break;
          }
        }
        final countMatch = RegExp(
          r'(\d+)\s*chapters?',
          caseSensitive: false,
        ).firstMatch(ctxText);
        final chapCount = int.tryParse(countMatch?.group(1) ?? '') ?? 0;
        sourceEntries.add((url: fullUrl, lang: detectedLang, count: chapCount));
      }
      if (sourceEntries.isNotEmpty) {
        final wantedLangs = langs.map((e) => e.toLowerCase()).toSet();
        final matched = wantedLangs.isEmpty
            ? sourceEntries
            : sourceEntries
                .where(
                  (e) =>
                      e.lang != null && wantedLangs.contains(e.lang!.toLowerCase()),
                )
                .toList();
        final pool = matched.isNotEmpty ? matched : sourceEntries;
        // Pick the single source with the most chapters per language so we don't
        // mix duplicate chapters from multiple scanlation groups together.
        final bestPerLang = <String, ({String url, String? lang, int count})>{};
        for (final entry in pool) {
          final key = (entry.lang ?? 'unknown').toLowerCase();
          final prev = bestPerLang[key];
          if (prev == null || entry.count > prev.count) {
            bestPerLang[key] = entry;
          }
        }
        final targets = bestPerLang.values.take(4);
        final fetchedDocs = <({dynamic doc, String? lang})>[];
        for (final target in targets) {
          try {
            final srcHtml = await _fetchHtml(target.url);
            fetchedDocs.add((doc: html_parser.parse(srcHtml), lang: target.lang));
          } catch (_) {}
        }
        if (fetchedDocs.isNotEmpty) {
          chapters.clear();
          seen.clear();
          for (final item in fetchedDocs) {
            extractChaptersFromDoc(
              item.doc,
              langOverride: item.lang?.toUpperCase(),
            );
          }
        }
      }
    }

    void sortChapters() {
      chapters.sort((a, b) {
        final na = double.tryParse(a.number) ?? -1;
        final nb = double.tryParse(b.number) ?? -1;
        return nb.compareTo(na);
      });
    }

    sortChapters();

    // Single-issue / gallery fallback (isolated in SingleIssueService).
    // Never run on multi-chapter series presets (mangaStream, madara, etc.).
    if (chapters.isEmpty && config.preset == SitePreset.generic) {
      final singleIssue = SingleIssueService.instance.detectSingleIssueChapter(
        doc: effectiveDoc,
        cleanMangaId: clean,
        loadedDetailUrl: loadedDetailUrl,
        baseUrl: _base,
        defaultLang: config.langs.isNotEmpty ? config.langs.first : null,
        pageImageSelector: config.selectors['pageImage'],
      );
      if (singleIssue != null) chapters.add(singleIssue);
    }

    final detailTypeText = doc
            .querySelector(
              '.tsinfo, .imptdt, .post-content_item, .info, .type, table',
            )
            ?.text ??
        '';
    final detailMangaType = _inferMangaType(
      detailTypeText.isNotEmpty ? detailTypeText : (doc.body?.text ?? ''),
    );

    if (chapters.length == 1) {
      final only = chapters.first;
      final lowerTitle = (only.title ?? '').toLowerCase();
      final pageCount = SingleIssueService.instance.extractPageCount(
        effectiveDoc,
        loadedDetailUrl ?? clean,
        _base,
      );
      final isOneshotSignal = config.preset == SitePreset.generic ||
          detailMangaType.toLowerCase() == 'oneshot' ||
          lowerTitle.contains('oneshot') ||
          lowerTitle.contains('one-shot') ||
          lowerTitle.contains('single issue') ||
          lowerTitle == 'chapter read' ||
          lowerTitle == 'read' ||
          only.number == '1' ||
          only.number == '0' ||
          pageCount >= 2;
      if (isOneshotSignal) {
        final existingPages = RegExp(r'(\d+)\s*pages?', caseSensitive: false)
            .firstMatch(only.title ?? '');
        final resolvedPages = existingPages != null
            ? (int.tryParse(existingPages.group(1) ?? '') ?? pageCount)
            : pageCount;
        chapters[0] = ChapterSummary(
          id: only.id,
          number: '1',
          title: resolvedPages > 0 ? 'Oneshot ($resolvedPages pages)' : 'Oneshot',
          releasedAt: only.releasedAt,
          lang: only.lang,
        );
      }
    }

    MangaDetail buildDetail() => MangaDetail(
          id: clean,
          sourceId: config.id,
          sourceName: config.name,
          title: title.isNotEmpty ? title : clean,
          coverUrl: coverUrl,
          mangaType: detailMangaType,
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
    if (_isMangaBakaApi) return '$_base/manga/$clean';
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
    if (_isMangaBakaApi) {
      throw Exception(
        'MangaBaka is a metadata database without hosted chapter pages. Use Open in WebView or another source to read.',
      );
    }
    if (config.preset == SitePreset.restApi) {
      return _restApiGetChapterPages(chapterId, mangaId: mangaId);
    }
    final clean = chapterId.replaceAll(RegExp(r'^/+|/+$'), '');
    final extPageUrl = _resolveExtensionTemplateUrl('page', id: clean);
    final candidates = <String>[
      if (extPageUrl != null) extPageUrl,
      ...(clean.contains('?')
          ? <String>['$_base/$clean']
          : <String>[
              '$_base/$clean/',
              '$_base/$clean',
              if (!clean.startsWith('manga/')) '$_base/manga/$clean/',
              if (mangaId != null && mangaId.isNotEmpty && !clean.contains('/'))
                '$_base/manga/$mangaId/$clean/',
            ]),
    ];

    String? body;
    String? loadedUrl;
    Object? lastErr;
    for (final url in candidates) {
      try {
        body = await _fetchHtml(url);
        loadedUrl = url;
        break;
      } on CloudflareChallengeException {
        rethrow;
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
    const specificReaderSelector =
        '#readerarea img, .reading-content img, #Baca_Komik img, #chimg-auh img, #_imageList img, .viewer_img img, .chapter-content img, .reader-area img';
    final pageSelector = config.selectors['pageImage'] ?? specificReaderSelector;
    var pages = _extractPageImgs(doc.querySelectorAll(pageSelector));
    final usedGenericFallback = pages.isEmpty;

    // Fallback 1: scan <main>/<article>, then all <body> <img> tags only when
    // specific reader containers returned nothing.
    if (pages.isEmpty) {
      pages = _extractPageImgs(doc.querySelectorAll('main img, article img'));
    }
    if (pages.isEmpty) {
      pages = _extractPageImgs(doc.querySelectorAll('body img'));
    }
    final initialCount = pages.length;

    // Fallback 2: script gallery URLs & paginated single-image gallery reader
    // (isolated in SingleIssueService).
    pages = await SingleIssueService.instance.resolveGalleryOrPaginatedPages(
      loadedUrl: loadedUrl,
      body: body,
      doc: doc,
      initialPages: pages,
      pageSelector: pageSelector,
      baseUrl: _base,
      fetchHtml: (url) => _fetchHtml(url, allowWebView: false),
      allowScriptOverride: usedGenericFallback,
    );

    // Fallback 3: WebView JS-rendered DOM fallback if no or truncated panels found
    // (e.g. SSR pages that only pre-render the first 3 panels).
    if (pages.length <= 4 && WebViewFetcher.instance.isSupported) {
      final rendered = await WebViewFetcher.instance.fetchRenderedHtml(
        loadedUrl,
        timeout: const Duration(seconds: 12),
        maxContentWait: const Duration(seconds: 8),
        waitForImages: true,
        priority: true,
      );
      if (rendered != null) {
        final wvDoc = html_parser.parse(rendered);
        var wvPages = _extractPageImgs(wvDoc.querySelectorAll(pageSelector));
        if (wvPages.length <= 4) {
          final bodyPages = _extractPageImgs(wvDoc.querySelectorAll('body img'));
          if (bodyPages.length > wvPages.length) {
            wvPages = bodyPages;
          }
        }
        if (wvPages.length > pages.length) {
          pages = wvPages;
        }
      }
    }

    AppLogger.instance.info(
      'Scraper',
      '[Reader] initial=$initialCount final=${pages.length}',
    );

    return ChapterPages(
      chapterId: clean,
      mangaId: mangaId ?? '',
      sourceId: config.id,
      title: title.isNotEmpty ? title : clean,
      pages: pages,
    );
  }
}
