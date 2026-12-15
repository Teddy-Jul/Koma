import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../models/manga.dart';
import 'app_logger.dart';

/// Isolated service for single-issue and gallery-style readers, sharing the
/// unified [ChapterSummary] model without coupling to chaptered scraper logic.
class SingleIssueService {
  SingleIssueService._();
  static final SingleIssueService instance = SingleIssueService._();

  bool _isChromeNav(dom.Element el) {
    var insideContent = false;
    var probe = el.parent;
    while (probe != null) {
      final pTag = (probe.localName ?? '').toLowerCase();
      if (pTag == 'main' || pTag == 'article') {
        insideContent = true;
        break;
      }
      if (pTag == 'body' || pTag == 'html') break;
      probe = probe.parent;
    }

    var cur = el.parent;
    while (cur != null) {
      final tag = (cur.localName ?? '').toLowerCase();
      if (tag == 'body' || tag == 'html') break;
      if (tag == 'nav' || tag == 'aside') return true;
      if ((tag == 'header' || tag == 'footer') && !insideContent) return true;
      final cls = (cur.attributes['class'] ?? '').toLowerCase();
      final id = (cur.attributes['id'] ?? '').toLowerCase();
      final tokens = cls.split(RegExp(r'\s+'));
      if (tokens.contains('sidebar') ||
          tokens.contains('site-sidebar') ||
          tokens.contains('widget-area') ||
          id == 'sidebar' ||
          id == 'secondary' ||
          cls.contains('related') ||
          id.contains('related') ||
          cls.contains('recommend') ||
          id.contains('recommend') ||
          cls.contains('similar') ||
          id.contains('similar') ||
          cls.contains('suggest') ||
          cls.contains('popular') ||
          cls.contains('widget') ||
          cls.contains('slider') ||
          cls.contains('carousel') ||
          cls.contains('trending') ||
          cls.contains('random') ||
          tokens.contains('code-block') ||
          tokens.contains('advertisement') ||
          tokens.any((t) => t == 'ad' || t == 'ads' || t.startsWith('ad-'))) {
        return true;
      }
      cur = cur.parent;
    }
    return false;
  }

  bool _isSameHostOrRelative(String href, String baseUrl) {
    final trimmed = href.trim();
    if (trimmed.isEmpty ||
        trimmed.startsWith('#') ||
        trimmed.toLowerCase().startsWith('javascript:') ||
        trimmed.toLowerCase().startsWith('mailto:')) {
      return false;
    }
    if (trimmed.startsWith('/')) return true;
    final uri = Uri.tryParse(trimmed);
    final baseUri = Uri.tryParse(baseUrl);
    if (uri == null || baseUri == null) return false;
    if (!uri.hasScheme) return true;
    final h1 = uri.host.replaceFirst('www.', '').toLowerCase();
    final h2 = baseUri.host.replaceFirst('www.', '').toLowerCase();
    return h1 == h2;
  }

  String _normalizeUrl(String? url, String baseUrl) {
    if (url == null || url.isEmpty) return '';
    final normalized = url.trim().replaceAll(' ', '%20');
    if (normalized.startsWith('//')) return 'https:$normalized';
    if (normalized.startsWith('/')) return '$baseUrl$normalized';
    return normalized;
  }

  String _extractPath(String? href) {
    if (href == null || href.isEmpty) return '';
    final uri = Uri.tryParse(href.trim());
    final path = (uri != null ? uri.path : href.trim())
        .replaceAll(RegExp(r'^/+|/+$'), '');
    if (uri != null && uri.queryParameters.containsKey('episode_no')) {
      return '$path?${uri.query}';
    }
    return path;
  }

  List<String> _extractPageImgs(List<dom.Element> imgs, String baseUrl) {
    return imgs
        .where((img) => !_isChromeNav(img))
        .map((img) {
          var rawSrc = (img.attributes['data-url'] ??
                  img.attributes['data-src'] ??
                  img.attributes['data-cfsrc'] ??
                  img.attributes['data-full-url'] ??
                  img.attributes['data-image'] ??
                  img.attributes['data-original'] ??
                  img.attributes['data-lazy'] ??
                  img.attributes['data-lazy-src'] ??
                  img.attributes['src'])
              ?.toString();
          if (rawSrc == null ||
              rawSrc.trim().isEmpty ||
              rawSrc.trim().startsWith('data:image/')) {
            final srcset = (img.attributes['data-srcset'] ??
                    img.attributes['srcset'] ??
                    '')
                .trim();
            if (srcset.isNotEmpty) {
              rawSrc = srcset.split(',').first.trim().split(' ').first.trim();
            } else if (rawSrc != null && rawSrc.trim().startsWith('data:image/')) {
              rawSrc = '';
            }
          }
          return _normalizeUrl(rawSrc, baseUrl);
        })
        .where((u) =>
            u.isNotEmpty &&
            !u.startsWith('data:image/') &&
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

  int extractPageCount(dom.Document doc, String detailPath, String baseUrl) {
    final infoBlocks = doc
        .querySelectorAll(
          '.tags, #tags, .tag-container, .info, #info, .gallery-info, .tsinfo, .imptdt, .pages, .meta, table',
        )
        .map((e) => e.text)
        .join(' ');
    final infoText = infoBlocks.trim().isNotEmpty
        ? infoBlocks
        : (doc.body?.text ?? '');
    final explicitMatch = RegExp(
      r'(?:pages?\s*[:\-\(]?\s*(\d{1,4})\s*\)?|(\d{1,4})\s*(?:pages?|halaman)\b)',
      caseSensitive: false,
    ).firstMatch(infoText);
    if (explicitMatch != null) {
      final rawNum = explicitMatch.group(1) ?? explicitMatch.group(2) ?? '';
      final parsed = int.tryParse(rawNum) ?? 0;
      if (parsed >= 2 && parsed <= 2000) return parsed;
    }

    final cleanDetail = detailPath.replaceAll(RegExp(r'^/+|/+$'), '');
    if (cleanDetail.isNotEmpty) {
      final thumbPageNums = <int>{};
      for (final a in doc.querySelectorAll('a[href]')) {
        if (a.querySelector('img') == null) continue;
        final href = (a.attributes['href'] ?? '').trim();
        if (!_isSameHostOrRelative(href, baseUrl)) continue;
        final path = _extractPath(href);
        if (!path.startsWith('$cleanDetail/')) continue;
        final tail = path.substring(cleanDetail.length + 1);
        final numVal = int.tryParse(tail);
        if (numVal != null && numVal >= 1 && numVal <= 2000) {
          thumbPageNums.add(numVal);
        }
      }
      if (thumbPageNums.length >= 2) {
        return thumbPageNums.reduce((a, b) => a > b ? a : b);
      }
    }
    return 0;
  }

  /// Detects a single-issue or gallery entry when normal chapter extraction
  /// yields no chapters.
  ChapterSummary? detectSingleIssueChapter({
    required dom.Document doc,
    required String cleanMangaId,
    required String? loadedDetailUrl,
    required String baseUrl,
    required String? defaultLang,
    String? pageImageSelector,
  }) {
    final detailPath =
        loadedDetailUrl != null ? _extractPath(loadedDetailUrl) : cleanMangaId;
    final pageCount = extractPageCount(doc, detailPath, baseUrl);
    String singleIssueLabel([int count = 0]) =>
        count > 0 ? 'Oneshot ($count pages)' : 'Oneshot';

    final readCtaRe = RegExp(
      r'^(?:read(?:\s+(?:now|online|manga|comic|chapter|gallery|free|all|first|1st))*|start\s+reading|continue\s+reading|view\s+(?:gallery|all|pages)|open\s+reader|baca(?:\s+(?:sekarang|komik|online))?|mulai\s+baca)(?:\s*[\(\[]?\s*\d+\s*(?:pages?|p|hal(?:aman)?)?[\)\]]?)?$',
      caseSensitive: false,
    );
    final detailSlug =
        detailPath.split('/').where((s) => s.isNotEmpty).lastOrNull ?? '';

    for (final a in doc.querySelectorAll('a[href]')) {
      if (_isChromeNav(a)) continue;
      final href = (a.attributes['href'] ?? '').trim();
      if (!_isSameHostOrRelative(href, baseUrl)) continue;
      final label = (a.text.trim().isNotEmpty
              ? a.text
              : (a.attributes['title'] ?? a.attributes['aria-label'] ?? ''))
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final targetPath = _extractPath(href);
      if (targetPath.isEmpty || targetPath == detailPath) continue;
      final belongsToDetail = detailSlug.isEmpty ||
          targetPath.startsWith(detailPath) ||
          targetPath.contains(detailSlug);
      if (!belongsToDetail) continue;
      final isReadUrl = (detailPath.isNotEmpty &&
              (targetPath == '$detailPath/read' ||
                  targetPath == '$detailPath/reader' ||
                  targetPath.startsWith('$detailPath/read/') ||
                  targetPath.startsWith('$detailPath/reader/'))) ||
          (detailSlug.isNotEmpty &&
              targetPath.contains(detailSlug) &&
              RegExp(r'(?:^|/)(?:read|reader)(?:/|$)|(?:/(?:chapter|ch)-?1|/(?:0?1|page/1))$')
                  .hasMatch(targetPath));
      if (!readCtaRe.hasMatch(label) &&
          !label.toLowerCase().contains('read now') &&
          !label.toLowerCase().contains('start reading') &&
          !isReadUrl) {
        continue;
      }
      AppLogger.instance.info(
        'Scraper',
        '[SingleIssue] Matched read CTA strategy (pages=$pageCount)',
      );
      return ChapterSummary(
        id: targetPath,
        number: '1',
        title: singleIssueLabel(pageCount),
        lang: defaultLang,
      );
    }

    if (detailPath.isNotEmpty || detailSlug.isNotEmpty) {
      for (final a in doc.querySelectorAll('a[href]')) {
        if (_isChromeNav(a)) continue;
        final href = (a.attributes['href'] ?? '').trim();
        if (!_isSameHostOrRelative(href, baseUrl)) continue;
        final targetPath = _extractPath(href);
        if (targetPath.isEmpty) continue;
        final hasQueryPage1 = href.contains('?page=1') || href.contains('?p=1');
        if (targetPath == detailPath && !hasQueryPage1) continue;
        final sub = (detailPath.isNotEmpty &&
                targetPath.startsWith('$detailPath/'))
            ? targetPath.substring(detailPath.length + 1)
            : (detailSlug.isNotEmpty && targetPath.startsWith('$detailSlug/'))
                ? targetPath.substring(detailSlug.length + 1)
                : '';
        final belongsToDetail = sub.isNotEmpty ||
            targetPath == detailPath ||
            (detailSlug.isNotEmpty && targetPath.contains(detailSlug));
        final isGalleryStart = belongsToDetail &&
            (sub == '1' ||
                sub == '01' ||
                sub == 'page/1' ||
                RegExp(r'^(?:[a-z]{2,12}/)?p/0?1$', caseSensitive: false)
                    .hasMatch(sub) ||
                RegExp(r'(?:^|/)(?:[a-z]{2,12}/)?p/0?1$', caseSensitive: false)
                    .hasMatch(targetPath) ||
                hasQueryPage1);
        if (!isGalleryStart) continue;
        final resolvedTarget = hasQueryPage1
            ? '$targetPath?${Uri.tryParse(_normalizeUrl(href, baseUrl))?.query ?? 'page=1'}'
            : targetPath;
        AppLogger.instance.info(
          'Scraper',
          '[SingleIssue] Matched gallery page-1 strategy (pages=$pageCount)',
        );
        return ChapterSummary(
          id: resolvedTarget,
          number: '1',
          title: singleIssueLabel(pageCount),
          lang: defaultLang,
        );
      }

      for (final a in doc.querySelectorAll('a[href]')) {
        if (_isChromeNav(a)) continue;
        final href = (a.attributes['href'] ?? '').trim();
        if (!_isSameHostOrRelative(href, baseUrl)) continue;
        final targetPath = _extractPath(href);
        final sub = (detailPath.isNotEmpty &&
                targetPath.startsWith('$detailPath/'))
            ? targetPath.substring(detailPath.length + 1).toLowerCase()
            : (detailSlug.isNotEmpty && targetPath.startsWith('$detailSlug/'))
                ? targetPath.substring(detailSlug.length + 1).toLowerCase()
                : '';
        if (sub.isEmpty ||
            sub.contains('comment') ||
            sub.contains('share') ||
            sub.contains('report') ||
            sub.contains('edit') ||
            sub.contains('feed')) {
          continue;
        }
        AppLogger.instance.info(
          'Scraper',
          '[SingleIssue] Matched detail sub-path strategy (pages=$pageCount)',
        );
        return ChapterSummary(
          id: targetPath,
          number: '1',
          title: singleIssueLabel(pageCount),
          lang: defaultLang,
        );
      }
    }

    final singleIssueId =
        loadedDetailUrl != null ? _extractPath(loadedDetailUrl) : cleanMangaId;
    if (singleIssueId.isEmpty) return null;

    final isSeriesDetailPage = doc.querySelector(
          '#chapterlist, .chapterlist, #chapter_list, .chapter_list, .listeps, .eps_lst, .eplister, .wp-manga-chapter, #Daftar_Chapter, .tsinfo, .infox, .post-content_item',
        ) !=
        null;

    const readerOnlySelector =
        '#readerarea img, .reading-content img, #Baca_Komik img, #chimg-auh img, #_imageList img, .viewer_img img';
    final pageSel = pageImageSelector ??
        (isSeriesDetailPage
            ? readerOnlySelector
            : '$readerOnlySelector, main img, article img');
    var directPanels = _extractPageImgs(doc.querySelectorAll(pageSel), baseUrl);
    if (directPanels.isEmpty && !isSeriesDetailPage) {
      directPanels = _extractPageImgs(doc.querySelectorAll('body img'), baseUrl);
    }
    directPanels = directPanels.where((u) {
      final lower = u.toLowerCase();
      return !lower.contains('cover') &&
          !lower.contains('/thumb/') &&
          !lower.contains('/thumbs/') &&
          !RegExp(
            r'/\d+t\.(?:webp|jpg|jpeg|png|avif)(?:\?|$)',
            caseSensitive: false,
          ).hasMatch(lower);
    }).toList();

    if (directPanels.length >= 2) {
      final hasPagination = doc.querySelector(
            '.pagination a, .page-numbers a, a[href*="?p="], a[href*="?page="], a[href*="/page/"]',
          ) !=
          null;
      final count = pageCount > directPanels.length
          ? pageCount
          : (hasPagination && pageCount == 0 ? 0 : directPanels.length);
      AppLogger.instance.info(
        'Scraper',
        '[SingleIssue] Matched direct-panels strategy (pages=$count)',
      );
      return ChapterSummary(
        id: singleIssueId,
        number: '1',
        title: singleIssueLabel(count),
        lang: defaultLang,
      );
    }

    if (pageCount >= 2) {
      AppLogger.instance.info(
        'Scraper',
        '[SingleIssue] Matched page-count metadata strategy (pages=$pageCount, anchors=${doc.querySelectorAll("a[href]").length})',
      );
      return ChapterSummary(
        id: singleIssueId,
        number: '1',
        title: singleIssueLabel(pageCount),
        lang: defaultLang,
      );
    }

    for (final el in doc.querySelectorAll(
      'button[data-href], button[data-url], a[data-href], [onclick]',
    )) {
      if (_isChromeNav(el)) continue;
      var raw = (el.attributes['data-href'] ?? el.attributes['data-url'] ?? '')
          .trim();
      if (raw.isEmpty) {
        final onclick = el.attributes['onclick'] ?? '';
        final m = RegExp(
          r'''(?:location\.href|window\.open)\s*=?\s*\(?\s*["']([^"']+)["']''',
        ).firstMatch(onclick);
        if (m != null) raw = m.group(1) ?? '';
      }
      if (raw.isEmpty || !_isSameHostOrRelative(raw, baseUrl)) continue;
      final targetPath = _extractPath(raw);
      if (targetPath.isEmpty || targetPath == detailPath) continue;
      AppLogger.instance.info(
        'Scraper',
        '[SingleIssue] Matched button/onclick redirect strategy (pages=$pageCount)',
      );
      return ChapterSummary(
        id: targetPath,
        number: '1',
        title: singleIssueLabel(pageCount),
        lang: defaultLang,
      );
    }

    AppLogger.instance.info(
      'Scraper',
      '[SingleIssue] No single-issue chapter found (anchors=${doc.querySelectorAll("a[href]").length}, pageCount=$pageCount)',
    );
    return null;
  }

  List<String> extractScriptGalleryUrls(String body, String baseUrl) {
    final normalizedBody = body
        .replaceAll(r'\/', '/')
        .replaceAll(r'\u002F', '/')
        .replaceAll(r'\u002f', '/')
        .replaceAll(r'\u0026', '&')
        .replaceAll('&amp;', '&');
    final matches = RegExp(
      r'''(?:https?:)?//[^"\\\s<>']+\.(?:webp|jpg|jpeg|png|avif)(?:\?[^"\\\s<>']*)?''',
      caseSensitive: false,
    ).allMatches(normalizedBody);
    final relMatches = RegExp(
      r'''["'](/[^"\\\s<>']+\.(?:webp|jpg|jpeg|png|avif)(?:\?[^"\\\s<>']*)?)["']''',
      caseSensitive: false,
    ).allMatches(normalizedBody);

    final candidates = <String>{};
    for (final raw in [
      ...matches.map((m) => m.group(0) ?? ''),
      ...relMatches.map((m) => _normalizeUrl(m.group(1), baseUrl)),
    ]) {
      var u = raw;
      if (u.isEmpty) continue;
      if (u.startsWith('//')) u = 'https:$u';
      final lower = u.toLowerCase();
      if (lower.contains('coming%20soon') ||
          lower.contains('img%20link') ||
          lower.contains('cover') ||
          lower.contains('thumbnail') ||
          lower.contains('thumb.') ||
          lower.contains('/thumb/') ||
          lower.contains('/thumbs/') ||
          lower.contains('logo') ||
          lower.contains('avatar') ||
          lower.contains('favicon') ||
          lower.contains('sprite') ||
          lower.contains('banner')) {
        continue;
      }
      if (RegExp(
        r'/\d+t\.(?:webp|jpg|jpeg|png|avif)(?:\?|$)',
        caseSensitive: false,
      ).hasMatch(lower)) {
        continue;
      }
      candidates.add(u);
    }
    if (candidates.isEmpty) return const [];

    final chapterScoped = candidates
        .where((u) =>
            u.contains('/chapter') || u.contains('/upload') || u.contains('/M/'))
        .toList();
    if (chapterScoped.length >= 2) return chapterScoped;

    final byDir = <String, List<String>>{};
    for (final u in candidates) {
      final slash = u.lastIndexOf('/');
      if (slash <= 8) continue;
      final dir = u.substring(0, slash);
      byDir.putIfAbsent(dir, () => []).add(u);
    }
    List<String> bestGroup = const [];
    for (final group in byDir.values) {
      if (group.length > bestGroup.length) bestGroup = group;
    }
    if (bestGroup.length < 2) return chapterScoped;

    int pageNumOf(String url) {
      final m = RegExp(
        r'/0*(\d+)\.(?:webp|jpg|jpeg|png|avif)',
        caseSensitive: false,
      ).firstMatch(url);
      return m != null ? (int.tryParse(m.group(1)!) ?? 999999) : 999999;
    }

    bestGroup.sort((a, b) {
      final pa = pageNumOf(a);
      final pb = pageNumOf(b);
      return pa != pb ? pa.compareTo(pb) : a.compareTo(b);
    });
    return bestGroup;
  }

  /// Resolves gallery pages from inline script arrays or paginated single-image
  /// reader URLs (e.g. `/p/1/` -> `/p/2/`, `/p/3/`, ...).
  Future<List<String>> resolveGalleryOrPaginatedPages({
    required String loadedUrl,
    required String body,
    required dom.Document doc,
    required List<String> initialPages,
    required String pageSelector,
    required String baseUrl,
    required Future<String> Function(String url) fetchHtml,
    bool allowScriptOverride = false,
  }) async {
    var pages = initialPages;
    final hasPlaceholders = pages.every(
      (u) => u.contains('Coming%20Soon') || u.contains('img%20link'),
    );
    if (pages.length <= 1 || hasPlaceholders || allowScriptOverride) {
      final scriptUrls = extractScriptGalleryUrls(body, baseUrl);
      if (scriptUrls.length > pages.length ||
          (scriptUrls.isNotEmpty && hasPlaceholders)) {
        AppLogger.instance.info(
          'Scraper',
          '[Gallery] Extracted ${scriptUrls.length} images via script-urls',
        );
        pages = scriptUrls;
      }
    }

    if (pages.length == 1) {
      final paginated = await _collectPaginatedGalleryPages(
        loadedUrl: loadedUrl,
        doc: doc,
        firstPageImg: pages.first,
        pageSelector: pageSelector,
        baseUrl: baseUrl,
        fetchHtml: fetchHtml,
      );
      if (paginated.length > pages.length) {
        AppLogger.instance.info(
          'Scraper',
          '[Gallery] Collected ${paginated.length} images via paginated-gallery',
        );
        pages = paginated;
      }
    }
    return pages;
  }

  Future<List<String>> _collectPaginatedGalleryPages({
    required String loadedUrl,
    required dom.Document doc,
    required String firstPageImg,
    required String pageSelector,
    required String baseUrl,
    required Future<String> Function(String url) fetchHtml,
  }) async {
    final uri = Uri.tryParse(loadedUrl);
    if (uri == null) return const [];

    int totalPages = 0;
    final pagerText = doc
            .querySelector(
              '.pagination, .page-number, .num-pages, .reader-pagination, .pager',
            )
            ?.text ??
        (doc.body?.text ?? '');
    final ratioMatch = RegExp(
      r'(?:^|\s)(?:page\s*)?1\s*(?:/|of)\s*(\d{1,3})(?:\s|$)',
      caseSensitive: false,
    ).firstMatch(pagerText);
    if (ratioMatch != null) {
      totalPages = int.tryParse(ratioMatch.group(1) ?? '') ?? 0;
    }

    final basePath = uri.path.replaceAll(RegExp(r'/$'), '');
    final prefixMatch = RegExp(r'^(.*/)(?:0*1)$').firstMatch(basePath);
    if (totalPages < 2 && prefixMatch != null) {
      final prefix = prefixMatch.group(1)!;
      for (final a in doc.querySelectorAll('a[href]')) {
        final href = (a.attributes['href'] ?? '').trim();
        if (!_isSameHostOrRelative(href, baseUrl)) continue;
        final resolved = Uri.tryParse(_normalizeUrl(href, baseUrl));
        if (resolved == null) continue;
        final p = resolved.path.replaceAll(RegExp(r'/$'), '');
        if (!p.startsWith(prefix)) continue;
        final n = int.tryParse(p.substring(prefix.length)) ?? 0;
        if (n > totalPages && n <= 200) totalPages = n;
      }
    }

    if (totalPages < 2 || prefixMatch == null) return const [];
    final cappedTotal = totalPages > 100 ? 100 : totalPages;
    final prefix = prefixMatch.group(1)!;
    final hadTrailingSlash = uri.path.endsWith('/');

    final pageUrls = <String>[
      for (int i = 2; i <= cappedTotal; i++)
        uri
            .replace(path: '$prefix$i${hadTrailingSlash ? '/' : ''}')
            .toString(),
    ];

    final collected = <String>[firstPageImg];
    const batchSize = 3;
    Future<String?> fetchPageImg(String url) async {
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          final html = await fetchHtml(url);
          final pDoc = html_parser.parse(html);
          var imgs = _extractPageImgs(
            pDoc.querySelectorAll(pageSelector),
            baseUrl,
          );
          if (imgs.isEmpty) {
            imgs = _extractPageImgs(pDoc.querySelectorAll('body img'), baseUrl);
          }
          final clean = imgs.where((u) {
            final lower = u.toLowerCase();
            return !lower.contains('cover') &&
                !lower.contains('/thumb/') &&
                !lower.contains('/thumbs/');
          }).toList();
          if (clean.isNotEmpty) return clean.first;
        } catch (_) {}
        if (attempt == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      }
      return null;
    }

    for (int i = 0; i < pageUrls.length; i += batchSize) {
      final batch = pageUrls.sublist(
        i,
        i + batchSize > pageUrls.length ? pageUrls.length : i + batchSize,
      );
      final results = await Future.wait(batch.map(fetchPageImg));
      for (final img in results) {
        if (img != null && img.isNotEmpty) collected.add(img);
      }
    }
    return collected;
  }
}
