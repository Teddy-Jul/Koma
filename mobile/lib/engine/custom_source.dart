import 'dart:convert';
import 'package:html/parser.dart' as html_parser;

import '../models/manga.dart';
import 'compare.dart';
import 'http_client.dart';
import 'manga_source.dart';
import 'security.dart';

enum SitePreset { komiku, mangaStream, madara, generic }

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

Future<CustomSourceConfig> buildCustomConfigFromUrl({
  required String rawUrl,
  String? name,
  List<String> langs = const ['id', 'en'],
}) async {
  final formatted = (rawUrl.startsWith('http://') || rawUrl.startsWith('https://'))
      ? rawUrl.trim()
      : 'https://${rawUrl.trim()}';
  final parsed = SecurityGuard.validateExternalUrl(formatted);
  final baseUrl = '${parsed.scheme}://${parsed.host}';

  final res = await AppHttpClient.instance.client.get(
    Uri.parse(baseUrl),
    headers: const {
      'User-Agent':
          'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/124.0.0.0 Mobile Safari/537.36',
    },
  ).timeout(const Duration(seconds: 15));

  final preset = detectSitePreset(res.body, baseUrl);
  final hostClean = parsed.host.replaceFirst('www.', '');
  final id = hostClean.replaceAll('.', '-').toLowerCase();

  return CustomSourceConfig(
    id: id,
    name: (name != null && name.trim().isNotEmpty) ? name.trim() : hostClean,
    baseUrl: baseUrl,
    langs: langs,
    description: 'Custom site (${preset.name} layout)',
    preset: preset,
  );
}

class CustomSiteSource extends MangaSource {
  final CustomSourceConfig config;
  static const Duration _timeout = Duration(seconds: 15);
  static const String _ua =
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';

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
      };

  Future<String> _fetchHtml(String url) async {
    final res = await AppHttpClient.instance.client
        .get(Uri.parse(url), headers: imageHeaders)
        .timeout(_timeout);
    if (res.statusCode != 200) {
      throw Exception('${config.name} HTTP ${res.statusCode}');
    }
    return res.body;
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
    final path = uri != null ? uri.path : href.trim();
    return path
        .replaceFirst(RegExp(r'^/'), '')
        .replaceFirst(RegExp(r'^(manga|komik|series)/'), '')
        .replaceFirst(RegExp(r'/$'), '');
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
      case SitePreset.generic:
        cardSel = 'article, .card, .item, li';
        linkSel = 'a';
        titleSel = 'h2, h3, h4, a';
        imgSel = 'img';
        chSel = 'span, .chapter';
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
      var title = card.querySelector(titleSel)?.text.trim() ?? '';
      if (title.isEmpty) {
        title = (img?.attributes['alt'] ?? card.attributes['title'] ?? '').trim();
      }
      // Strip concatenated type badge prefixes like "ManhuaMagic Emperor"
      title = title
          .replaceFirst(RegExp(r'^(Manga|Manhwa|Manhua)(?=[A-Z0-9])'), '')
          .trim();
      if (title.isEmpty || title.length > 140) continue;

      final coverUrl = _normalizeUrl(
        img?.attributes['data-src'] ??
            img?.attributes['data-lazy-src'] ??
            img?.attributes['src'],
      );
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
    return results;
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
            SitePreset.generic => _base,
          };
    try {
      final cards = _parseCards(await _fetchHtml(url));
      if (cards.isNotEmpty || url == _base) return cards;
    } catch (_) {}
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
        : (config.preset == SitePreset.madara
            ? '$_base/?s=$encoded&post_type=wp-manga'
            : '$_base/?s=$encoded');
    return _parseCards(await _fetchHtml(url));
  }

  @override
  Future<MangaDetail> getMangaDetails(String mangaId, List<String> langs) async {
    final clean = mangaId.replaceAll(RegExp(r'^/+|/+$'), '');
    final detailPath = config.selectors['detailPath'];
    final candidates = <String>[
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
      '$_base/komik/$clean/',
      '$_base/komik/$clean',
      '$_base/series/$clean/',
      '$_base/series/$clean',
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

    final title =
        doc.querySelector('h1, .entry-title, #Judul h1')?.text.trim() ?? clean;
    final img = doc.querySelector('.thumb img, .summary_image img, .ims img');
    final coverUrl = _normalizeUrl(
      img?.attributes['data-src'] ?? img?.attributes['src'],
    );
    final desc = doc
            .querySelector('.entry-content p, .summary__content p, .desc, #Sinopsis p')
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
        "#chapterlist li a, .wp-manga-chapter a, #Daftar_Chapter td.judulseries a, a[href*='/chapter/'], a[href*='-chapter-']";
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
    Object? lastErr;
    for (final url in candidates) {
      try {
        body = await _fetchHtml(url);
        break;
      } catch (e) {
        lastErr = e;
      }
    }
    if (body == null) {
      throw lastErr ?? Exception('${config.name} failed to load chapter');
    }

    final doc = html_parser.parse(body);

    final title = doc.querySelector('h1, .entry-title')?.text.trim() ?? clean;
    final pageSelector = config.selectors['pageImage'] ??
        '#readerarea img, .reading-content img, #Baca_Komik img, main img';
    final pages = doc
        .querySelectorAll(pageSelector)
        .map((img) => _normalizeUrl(
              img.attributes['data-src'] ??
                  img.attributes['data-lazy-src'] ??
                  img.attributes['src'],
            ))
        .where((u) =>
            u.isNotEmpty &&
            !u.contains('loading') &&
            !u.contains('logo') &&
            !u.contains('avatar') &&
            !u.endsWith('.svg'))
        .toList();

    return ChapterPages(
      chapterId: clean,
      mangaId: mangaId ?? '',
      sourceId: config.id,
      title: title.isNotEmpty ? title : clean,
      pages: pages,
    );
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
        baseUrl: 'https://v7.kiryuu.to',
        langs: ['id'],
        description: 'Indonesian manga, manhwa & manhua',
        preset: SitePreset.generic,
        selectors: {
          'card': "a[href*='/manga/']",
          'link': 'a',
          'title': 'h3, h4',
          'image': 'img',
          'chapter': '.chapter, .ep',
        },
      ),
      CustomSourceConfig(
        id: 'komikcast',
        name: 'Komikcast',
        baseUrl: 'https://komikcast.info',
        langs: ['id'],
        description: 'Indonesian manga, manhwa & manhua',
        preset: SitePreset.generic,
        selectors: {
          'card': "a[href*='/manga/']",
          'link': 'a',
          'title': 'h3, h4',
          'image': 'img',
          'chapter': '.chapter, .ep',
          'detailPath': 'manga',
        },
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
