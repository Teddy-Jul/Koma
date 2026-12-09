import 'dart:convert';
import 'package:html/parser.dart' as html_parser;

import '../models/manga.dart';
import 'compare.dart';
import 'http_client.dart';
import 'manga_source.dart';

class KomikuSource extends MangaSource {
  static const String _baseUrl = 'https://komiku.org';
  static const String _apiUrl = 'https://api.komiku.org';
  static const Duration _timeout = Duration(seconds: 15);
  static const String _ua =
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';

  @override
  SourceStatusInfo get info => const SourceStatusInfo(
        id: 'komiku',
        name: 'Komiku',
        baseUrl: _baseUrl,
        langs: ['id'],
        description: 'Komiku.id Indonesian manga, manhwa & manhua',
        enabled: true,
      );

  @override
  Map<String, String> get imageHeaders => const {
        'Referer': '$_baseUrl/',
        'User-Agent': _ua,
      };

  Future<String> _fetchHtml(String url) async {
    final res = await AppHttpClient.instance.client.get(
      Uri.parse(url),
      headers: {
        ...imageHeaders,
        'Accept-Language': 'id-ID,id;q=0.9,en;q=0.8',
      },
    ).timeout(_timeout);
    if (res.statusCode != 200) {
      throw Exception('Komiku HTTP ${res.statusCode}');
    }
    return utf8.decode(res.bodyBytes, allowMalformed: true);
  }

  String _normalizeUrl(String? url) {
    if (url == null || url.isEmpty) return '';
    if (url.startsWith('//')) return 'https:$url';
    if (url.startsWith('/')) return '$_baseUrl$url';
    return url;
  }

  String _extractSlug(String? href) {
    if (href == null || href.isEmpty) return '';
    final uri = Uri.tryParse(href.trim());
    final path = uri != null ? uri.path : href.trim();
    return path
        .replaceFirst(RegExp(r'^/'), '')
        .replaceFirst(RegExp(r'^(manga|ch)/'), '')
        .replaceFirst(RegExp(r'/$'), '');
  }

  String _parseType(String text) {
    final lower = text.toLowerCase();
    if (lower.contains('manhwa')) return 'Manhwa';
    if (lower.contains('manhua')) return 'Manhua';
    if (lower.contains('manga')) return 'Manga';
    return 'Unknown';
  }

  List<MangaSummary> _parseCards(String body) {
    final doc = html_parser.parse(body);
    final results = <MangaSummary>[];
    final seen = <String>{};

    for (final card in doc.querySelectorAll('.bge, article.ls2, .ls4')) {
      final link = card.querySelector('.kan a, .bgei a, .ls2v a, .ls2j h3 a, a');
      final id = _extractSlug(link?.attributes['href']);
      if (id.isEmpty || !seen.add(id)) continue;

      final title =
          card.querySelector('.kan h3, .ls2j h3 a, h3, h4')?.text.trim() ?? '';
      if (title.isEmpty) continue;

      final img = card.querySelector('.bgei img, .ls2v img, img');
      final coverUrl = _normalizeUrl(
        img?.attributes['data-src'] ?? img?.attributes['src'],
      );
      final typeText =
          card.querySelector('.tpe1_inf b, .tpe1_inf, .ls2t')?.text ?? '';
      final genreText = card.querySelector('.ls2t')?.text.trim() ?? '';
      final genres = genreText
          .split(RegExp(r'[,/•]'))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      final chEls = card.querySelectorAll('.new1 a, .up, .ls2l, .kan span');
      final latestCh = chEls.isNotEmpty ? chEls.last.text.trim() : null;

      results.add(
        MangaSummary(
          id: id,
          sourceId: 'komiku',
          sourceName: 'Komiku',
          title: title,
          coverUrl: coverUrl,
          latestChapter: (latestCh != null && latestCh.isNotEmpty) ? latestCh : null,
          chapterNumber: parseChapterNumber(latestCh),
          mangaType: _parseType(typeText),
          langs: const ['id'],
          genres: genres,
        ),
      );
    }

    return results;
  }

  @override
  Future<List<MangaSummary>> getLatest(int page, List<String> langs) async {
    final url =
        page <= 1 ? '$_baseUrl/pustaka/' : '$_baseUrl/pustaka/page/$page/';
    final html = await _fetchHtml(url);
    return _parseCards(html);
  }

  @override
  Future<List<MangaSummary>> search(
    String query,
    int page,
    List<String> langs,
  ) async {
    final encoded = Uri.encodeQueryComponent(query);
    final html = await _fetchHtml('$_apiUrl/?post_type=manga&s=$encoded');
    return _parseCards(html);
  }

  @override
  Future<MangaDetail> getMangaDetails(String mangaId, List<String> langs) async {
    final clean = mangaId.replaceAll(RegExp(r'^/+|/+$'), '');
    final body = await _fetchHtml('$_baseUrl/manga/$clean/');
    final doc = html_parser.parse(body);

    final title = doc.querySelector('#Judul h1, h1')?.text.trim();
    final img = doc.querySelector('.ims img');
    final coverUrl = _normalizeUrl(
      img?.attributes['data-src'] ?? img?.attributes['src'],
    );
    final desc =
        doc.querySelector('.desc, #Sinopsis p')?.text.trim() ?? 'Tidak ada sinopsis.';

    String? author;
    String? status;
    String mangaType = 'Unknown';
    for (final row in doc.querySelectorAll('.inftable tr')) {
      final cells = row.querySelectorAll('td');
      if (cells.length >= 2) {
        final label = cells[0].text.toLowerCase();
        final val = cells[1].text.trim();
        if (label.contains('pengarang') || label.contains('author')) {
          author = val;
        } else if (label.contains('status')) {
          status = val;
        } else if (label.contains('jenis')) {
          mangaType = _parseType(val);
        }
      }
    }

    final genres = doc
        .querySelectorAll('ul.genre li a, .genre a')
        .map((e) => e.text.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    final chapters = <ChapterSummary>[];
    final seen = <String>{};
    for (final row in doc.querySelectorAll('#Daftar_Chapter tr, table.Daftar_Chapter tr')) {
      final link = row.querySelector('td.judulseries a, a');
      final chId = _extractSlug(link?.attributes['href']);
      if (chId.isEmpty || !seen.add(chId)) continue;
      final rawTitle = link?.text.trim() ?? chId;
      final num = parseChapterNumber(rawTitle);
      final number = num > 0
          ? (num == num.roundToDouble() ? num.toInt().toString() : num.toString())
          : rawTitle;
      final releasedAt = row.querySelector('td.tanggalseries')?.text.trim();

      chapters.add(
        ChapterSummary(
          id: chId,
          number: number,
          title: rawTitle,
          releasedAt: (releasedAt != null && releasedAt.isNotEmpty) ? releasedAt : null,
          lang: 'id',
        ),
      );
    }

    return MangaDetail(
      id: clean,
      sourceId: 'komiku',
      sourceName: 'Komiku',
      title: (title != null && title.isNotEmpty) ? title : clean,
      coverUrl: coverUrl,
      mangaType: mangaType,
      status: status,
      author: author,
      description: desc,
      genres: genres,
      chapters: chapters,
    );
  }

  @override
  Future<ChapterPages> getChapterPages(String chapterId, {String? mangaId}) async {
    final clean = chapterId.replaceAll(RegExp(r'^/+|/+$'), '');
    final body = await _fetchHtml('$_baseUrl/$clean/');
    final doc = html_parser.parse(body);

    final title = doc.querySelector('#Judul h1, h1')?.text.trim() ?? clean;
    final pages = doc
        .querySelectorAll('#Baca_Komik img')
        .map((img) => _normalizeUrl(
              img.attributes['data-src'] ?? img.attributes['src'],
            ))
        .where((u) => u.isNotEmpty && !u.contains('loading'))
        .toList();

    final prevHref =
        doc.querySelector('a[aria-label="Prev"], .nxpr a.prev')?.attributes['href'];
    final nextHref =
        doc.querySelector('a[aria-label="Next"], .nxpr a.next')?.attributes['href'];

    return ChapterPages(
      chapterId: clean,
      mangaId: mangaId ?? '',
      sourceId: 'komiku',
      title: title.isNotEmpty ? title : clean,
      pages: pages,
      prevChapterId: prevHref != null ? _extractSlug(prevHref) : null,
      nextChapterId: nextHref != null ? _extractSlug(nextHref) : null,
    );
  }
}
