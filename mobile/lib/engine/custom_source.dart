import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

import '../models/manga.dart';
import 'compare.dart';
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

  const CustomSourceConfig({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.langs,
    required this.description,
    required this.preset,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'base_url': baseUrl,
        'langs': langs.join(','),
        'description': description,
        'preset': preset.name,
      };

  factory CustomSourceConfig.fromMap(Map<String, dynamic> map) {
    final presetStr = map['preset'] as String? ?? 'generic';
    final preset = SitePreset.values.firstWhere(
      (p) => p.name == presetStr,
      orElse: () => SitePreset.generic,
    );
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

  final res = await http.get(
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
    final res = await http.get(Uri.parse(url), headers: imageHeaders).timeout(_timeout);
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

  List<MangaSummary> _parseCards(String body) {
    final doc = html_parser.parse(body);
    late String cardSel, linkSel, titleSel, imgSel, chSel;
    switch (config.preset) {
      case SitePreset.komiku:
        cardSel = '.bge';
        linkSel = '.kan a, .bgei a, a';
        titleSel = '.kan h3, h3, h4';
        imgSel = '.bgei img, img';
        chSel = '.new1 a, .up';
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

    final results = <MangaSummary>[];
    final seen = <String>{};
    for (final card in doc.querySelectorAll(cardSel)) {
      final id = _slug(card.querySelector(linkSel)?.attributes['href']);
      if (id.isEmpty || !seen.add(id)) continue;

      final title = card.querySelector(titleSel)?.text.trim() ?? '';
      if (title.isEmpty || title.length > 140) continue;

      final img = card.querySelector(imgSel);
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
    final url = switch (config.preset) {
      SitePreset.komiku =>
        page <= 1 ? '$_base/pustaka/' : '$_base/pustaka/page/$page/',
      SitePreset.mangaStream || SitePreset.madara =>
        page <= 1 ? '$_base/manga/' : '$_base/manga/page/$page/',
      SitePreset.generic => _base,
    };
    try {
      return _parseCards(await _fetchHtml(url));
    } catch (_) {
      if (url != _base) {
        return _parseCards(await _fetchHtml(_base));
      }
      rethrow;
    }
  }

  @override
  Future<List<MangaSummary>> search(
    String query,
    int page,
    List<String> langs,
  ) async {
    final encoded = Uri.encodeQueryComponent(query);
    final url = config.preset == SitePreset.madara
        ? '$_base/?s=$encoded&post_type=wp-manga'
        : '$_base/?s=$encoded';
    return _parseCards(await _fetchHtml(url));
  }

  @override
  Future<MangaDetail> getMangaDetails(String mangaId, List<String> langs) async {
    final clean = mangaId.replaceAll(RegExp(r'^/+|/+$'), '');
    final prefix = config.preset == SitePreset.mangaStream ? 'komik' : 'manga';
    late String body;
    try {
      body = await _fetchHtml('$_base/$prefix/$clean/');
    } catch (_) {
      body = await _fetchHtml('$_base/manga/$clean/');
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
    for (final a in doc.querySelectorAll(
      '#chapterlist li a, .wp-manga-chapter a, #Daftar_Chapter td.judulseries a',
    )) {
      final chId = _slug(a.attributes['href']);
      if (chId.isEmpty || !seen.add(chId)) continue;
      final rawTitle = a.text.trim();
      final num = parseChapterNumber(rawTitle);
      final number = num > 0
          ? (num == num.roundToDouble() ? num.toInt().toString() : num.toString())
          : rawTitle;
      chapters.add(
        ChapterSummary(
          id: chId,
          number: number,
          title: rawTitle,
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
    final body = await _fetchHtml('$_base/$clean/');
    final doc = html_parser.parse(body);

    final title = doc.querySelector('h1, .entry-title')?.text.trim() ?? clean;
    final pages = doc
        .querySelectorAll('#readerarea img, .reading-content img, #Baca_Komik img')
        .map((img) => _normalizeUrl(
              img.attributes['data-src'] ??
                  img.attributes['data-lazy-src'] ??
                  img.attributes['src'],
            ))
        .where((u) => u.isNotEmpty && !u.contains('loading'))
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
        id: 'komiku-org',
        name: 'Komiku.org',
        baseUrl: 'https://komiku.org',
        langs: ['id'],
        description: 'Komiku mirror (.org) Indonesian manga & manhwa',
        preset: SitePreset.komiku,
      ),
      CustomSourceConfig(
        id: 'keikomik',
        name: 'KeiKomik',
        baseUrl: 'https://keikomik.com',
        langs: ['id'],
        description: 'KeiKomik Indonesian manga & manhwa (MangaStream layout)',
        preset: SitePreset.mangaStream,
      ),
      CustomSourceConfig(
        id: 'kiryuu',
        name: 'Kiryuu',
        baseUrl: 'https://kiryuu.id',
        langs: ['id'],
        description: 'Kiryuu.id Indonesian manga, manhwa & manhua',
        preset: SitePreset.mangaStream,
      ),
      CustomSourceConfig(
        id: 'westmanga',
        name: 'WestManga',
        baseUrl: 'https://westmanga.fun',
        langs: ['id'],
        description: 'WestManga Indonesian manga & manhwa',
        preset: SitePreset.mangaStream,
      ),
    ];
