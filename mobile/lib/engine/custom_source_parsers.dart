part of 'custom_source.dart';

extension _CustomSourceParsers on CustomSiteSource {
  String _extractCleanSynopsis(dynamic doc) {
    final pEls = doc.querySelectorAll(
      '.entry-content p, .summary__content p, #Sinopsis p, .desc p, .summary p, p.synopsis, .synopsis p',
    );
    final rawBlocks = <String>[];
    for (final p in pEls) {
      if (_isNavOrAd(p)) continue;
      final t = p.text.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
      if (t.isEmpty) continue;
      if (RegExp(
        r'^(?:tags?|artists?|parod(?:y|ies)|characters?|pages?|language|categor(?:y|ies)|uploaded)\s*:',
        caseSensitive: false,
      ).hasMatch(t)) {
        continue;
      }
      rawBlocks.add(t);
    }
    var raw = '';
    if (rawBlocks.isNotEmpty) {
      raw = rawBlocks.join('\n\n');
    } else {
      final synEl = doc.querySelector(
        '.summary, .desc, #Sinopsis, .synopsis, .entry-content',
      );
      if (synEl != null && synEl.querySelectorAll('a').length <= 5) {
        raw = synEl.text.toString().trim();
      }
    }
    if (raw.isEmpty) {
      final headingBlocks = <String>[];
      for (final h in doc.querySelectorAll('h1, h2, h3, h4, h5, strong')) {
        final ht = h.text.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
        final hLower = ht.toLowerCase();
        if (ht.length <= 120 &&
            (hLower.startsWith('sinopsis') ||
                hLower.startsWith('synopsis') ||
                hLower == 'summary')) {
          var sib = h.nextElementSibling;
          while (sib != null) {
            final tag = (sib.localName ?? '').toString().toLowerCase();
            if (tag == 'h1' ||
                tag == 'h2' ||
                tag == 'h3' ||
                tag == 'h4' ||
                tag == 'h5' ||
                tag == 'hr') {
              break;
            }
            if (tag == 'p' || tag == 'div' || tag == 'span') {
              final st = sib.text.toString().trim();
              if (st.isNotEmpty) headingBlocks.add(st);
            }
            sib = sib.nextElementSibling;
          }
          if (headingBlocks.isEmpty && h.parent != null) {
            for (final p in h.parent.querySelectorAll('p')) {
              final pt = p.text.toString().trim();
              if (pt.isNotEmpty && pt != ht) headingBlocks.add(pt);
            }
          }
          if (headingBlocks.isNotEmpty) break;
        }
      }
      if (headingBlocks.isNotEmpty) {
        raw = headingBlocks.join('\n\n');
      }
    }
    if (raw.isEmpty) {
      final metaDesc = doc
              .querySelector(
                'meta[name="description"], meta[property="og:description"]',
              )
              ?.attributes['content']
              ?.toString()
              .trim() ??
          '';
      if (metaDesc.isNotEmpty) {
        final dashIdx = metaDesc.indexOf(' — ');
        raw = (dashIdx > 0 && dashIdx < 80)
            ? metaDesc.substring(dashIdx + 3).trim()
            : metaDesc;
      }
    }
    if (raw.isEmpty) return 'No synopsis available.';

    final seenLines = <String>{};
    final cleanedLines = <String>[];
    for (final line in raw.split('\n')) {
      final collapsed = line.replaceAll(RegExp(r'[ \t\r]+'), ' ').trim();
      if (collapsed.isEmpty) {
        if (cleanedLines.isNotEmpty && cleanedLines.last.isNotEmpty) {
          cleanedLines.add('');
        }
        continue;
      }
      final lower = collapsed.toLowerCase();
      if (cleanedLines.isEmpty &&
          (lower == 'sinopsis' ||
              lower == 'synopsis' ||
              lower == 'summary' ||
              lower.startsWith('sinopsis ') ||
              lower.startsWith('synopsis '))) {
        continue;
      }
      if (!seenLines.add(lower)) continue;
      cleanedLines.add(collapsed);
    }
    while (cleanedLines.isNotEmpty && cleanedLines.last.isEmpty) {
      cleanedLines.removeLast();
    }
    final joined = cleanedLines.join('\n').trim();
    return joined.isNotEmpty ? joined : 'No synopsis available.';
  }

  String _inferMangaType(String text) {
    final lower = text.toLowerCase();
    if (RegExp(r'\bmanhwa\b|\bkorean\b|\bwebtoon\b').hasMatch(lower) ||
        text.contains('🇰🇷')) {
      return 'Manhwa';
    }
    if (RegExp(r'\bmanhua\b|\bchinese\b').hasMatch(lower) ||
        text.contains('🇨🇳')) {
      return 'Manhua';
    }
    if (RegExp(r'\bmanga\b|\bjapanese\b').hasMatch(lower) ||
        text.contains('🇯🇵')) {
      return 'Manga';
    }
    return 'Unknown';
  }

  DateTime? _extractCardUpdatedAt(dynamic el, {DateTime? now}) {
    if (el == null) return null;
    try {
      final timeEl = el.querySelector('time[datetime], time[data-time], [data-time]');
      if (timeEl != null) {
        final dt = parseUpdatedAt(
          timeEl.attributes['datetime'] ??
              timeEl.attributes['data-time'] ??
              timeEl.text,
          now: now,
        );
        if (dt != null) return dt;
      }
      final dateEl = el.querySelector(
        '.date, .time, .updated, .chapterdate, .ch-date, .post-on, time',
      );
      if (dateEl != null) {
        final dt = parseUpdatedAt(dateEl.text, now: now);
        if (dt != null) return dt;
      }
      final rel = RegExp(
        r'\b(\d+\s*(?:(?:detik|menit|jam|hari|minggu|bulan|tahun)\s*(?:yang\s+lalu|lalu)|(?:seconds?|secs?|minutes?|mins?|hours?|hrs?|days?|weeks?|months?|years?|[smhdwy])\s*ago))\b',
        caseSensitive: false,
      ).firstMatch(el.text.toString());
      if (rel != null) {
        return parseUpdatedAt(rel.group(1), now: now);
      }
    } catch (_) {}
    return null;
  }

  bool _isNavOrAd(dynamic el) {
    var insideContent = false;
    var probe = el.parent;
    while (probe != null) {
      final pTag = (probe.localName ?? '').toString().toLowerCase();
      if (pTag == 'main' || pTag == 'article') {
        insideContent = true;
        break;
      }
      if (pTag == 'body' || pTag == 'html') break;
      probe = probe.parent;
    }

    var cur = el.parent;
    while (cur != null) {
      final tag = (cur.localName ?? '').toString().toLowerCase();
      if (tag == 'body' || tag == 'html') break;
      if (tag == 'nav' || tag == 'aside') {
        return true;
      }
      if ((tag == 'header' || tag == 'footer') && !insideContent) {
        return true;
      }
      final cls = (cur.attributes['class'] ?? '').toString().toLowerCase();
      final id = (cur.attributes['id'] ?? '').toString().toLowerCase();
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

  bool _isSameHostOrRelative(String href) {
    final trimmed = href.trim();
    if (trimmed.isEmpty ||
        trimmed.startsWith('#') ||
        trimmed.toLowerCase().startsWith('javascript:') ||
        trimmed.toLowerCase().startsWith('mailto:')) {
      return false;
    }
    if (trimmed.startsWith('/')) return true;
    final uri = Uri.tryParse(trimmed);
    final baseUri = Uri.tryParse(_base);
    if (uri == null || baseUri == null) return false;
    if (!uri.hasScheme) return true;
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
    final parseNow = DateTime.now();

    final inertiaRaw =
        doc.querySelector('#app[data-page], [data-page]')?.attributes['data-page'];
    if (inertiaRaw != null && inertiaRaw.isNotEmpty) {
      final inertiaCards = _parseInertiaCards(inertiaRaw);
      if (inertiaCards.isNotEmpty) return inertiaCards;
    }
    final initialDataRaw = doc.querySelector('script#initial-data')?.text.trim() ?? '';
    if (initialDataRaw.isNotEmpty) {
      final comixCards = _parseComixInitialDataCards(initialDataRaw);
      if (comixCards.isNotEmpty) return comixCards;
    }

    List<MangaSummary>? smartCards;
    if (config.preset == SitePreset.generic &&
        !config.selectors.containsKey('card')) {
      smartCards = _parseSmartGenericCards(doc);
      if (smartCards.length <= 3) {
        final relaxed = _parseSmartGenericCards(doc, requireRouteHint: false);
        if (relaxed.length > smartCards.length) smartCards = relaxed;
      }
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
    imgSel = config.selectors['cover'] ?? config.selectors['image'] ?? imgSel;
    chSel = config.selectors['latestChapter'] ?? config.selectors['chapter'] ?? chSel;
    final imgAttr = config.selectors['imageAttr'];

    final results = <MangaSummary>[];
    final seen = <String>{};
    for (final card in doc.querySelectorAll(cardSel)) {
      final href =
          card.attributes['href'] ?? card.querySelector(linkSel)?.attributes['href'];
      if (href != null &&
          RegExp(
            r'/(?:category|categories|genre|genres|tag|tags|artist|artists|character|characters|parody|parodies|group|groups|collection|collections|top|top-[a-z0-9-]+|ranking|rankings|leaderboard|explore|browse|katalog-komik|daftar-komik|pustaka|about|contact|privacy|terms|dmca|faq|login|register|popular|trending|top-rated|most-viewed|bookmarks?|history|schedule|jadwal|list-komik|daftar-isi)(?:$|/|\?)|/content/?$',
            caseSensitive: false,
          ).hasMatch(href)) {
        continue;
      }
      final id = _slug(href);
      if (id.isEmpty || !seen.add(id)) continue;
      final resolvedHref = _normalizeUrl(href);
      if (resolvedHref.startsWith(_base) && !resolvedHref.contains('/chapter')) {
        _resolvedDetailUrls.putIfAbsent(id, () => resolvedHref);
      }

      final img = card.querySelector(imgSel);
      final coverUrl = _normalizeUrl(
        (imgAttr != null && imgAttr.isNotEmpty ? img?.attributes[imgAttr] : null) ??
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
        'popular manga',
        'most popular',
        'trending',
        'top rated',
        'new releases',
        'latest updates',
        'genres',
        'genre',
        'ranking',
        'rankings',
        'menu',
        'login',
        'sign in',
        'search',
        'logo',
        'katalog',
        'katalog komik',
        'daftar',
        'daftar komik',
        'content',
        'contents',
        'pustaka',
        'archive',
        'library',
        'bookmarks',
        'bookmark',
        'history',
        'latest',
        'updates',
        'categories',
        'category',
        'tags',
        'tag',
        'all',
        'more',
        'next',
        'prev',
        'previous',
        'random',
        'about',
        'contact',
        'privacy',
        'terms',
        'dmca',
        'faq',
        'rss',
        'discord',
        'telegram',
        'donate',
        'komik',
        'manga',
        'manhwa',
        'manhua',
        'doujinshi',
        'oneshot',
        'novel',
        'comic',
        'comics',
      };
      var title = '';
      for (final el in card.querySelectorAll(titleSel)) {
        final t = el.text.trim();
        final tl = t.toLowerCase();
        if (t.isEmpty ||
            RegExp(r'^[\d\s.#"\x27]+$').hasMatch(t) ||
            ignoredGenericTitles.contains(tl) ||
            tl.startsWith('top ') ||
            tl.startsWith('most ')) {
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
        final typeNodeText = card
                .querySelector(
                  '.type, .manga-type, .flag, [class*="type"], .tpe1_inf',
                )
                ?.text ??
            '';
        mangaType = _inferMangaType(
          typeNodeText.isNotEmpty ? typeNodeText : card.text,
        );
        genres = card
            .querySelectorAll(
              '.genres a, .mgen a, .genre a, .mg_genres a, .tags a, .tag a, .themes a, .theme a, a[href*="/genre"], a[href*="/tag"], a[href*="/theme"]',
            )
            .map((e) => e.text.trim())
            .where((s) => s.isNotEmpty && s.length < 36)
            .toSet()
            .toList();
      }
      if ((card.text.contains('🔞') ||
              RegExp(
                r'(?:18\+|r-?18|\b(?:nsfw|adult|mature|smut|hentai|ecchi|erotica|erotic|doujinshi|yaoi|yuri|uncensored)\b)',
                caseSensitive: false,
              ).hasMatch(card.text) ||
              (config.selectors['latestPath'] ?? '')
                  .toLowerCase()
                  .contains('nsfw')) &&
          !genres.any((g) => g.toLowerCase() == 'nsfw')) {
        genres = [...genres, 'NSFW'];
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
          updatedAt: _extractCardUpdatedAt(card, now: parseNow),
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

    final parseNow = DateTime.now();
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
        updatedAt: _extractCardUpdatedAt(a.parent ?? a, now: parseNow),
      );
    }
    return grouped.values.toList();
  }

  /// Smart fallback for unknown websites: finds any link containing an image
  /// whose URL looks like a manga/comic/series page, without needing custom selectors.
  List<MangaSummary> _parseSmartGenericCards(dynamic doc, {bool requireRouteHint = true}) {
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

    final parseNow = DateTime.now();
    for (final a in doc.querySelectorAll('a')) {
      final href = (a.attributes['href'] ?? '').toString();
      if (href.isEmpty) continue;
      if (requireRouteHint &&
          !routeHint.hasMatch(href) &&
          !href.contains('title_no=')) {
        continue;
      }
      final navPath = Uri.tryParse(href)?.path ?? href;
      if (RegExp(
        r'/(?:type|category|categories|genre|genres|tag|tags|artist|artists|character|characters|parody|parodies|group|groups|collection|collections|top|top-[a-z0-9-]+|ranking|rankings|leaderboard|explore|browse|popular|trending|top-rated|most-viewed|list|library|search|login|register|account|akun|komentar|update|bookmarks?|history|schedule|jadwal)(?:/|\?|$)',
        caseSensitive: false,
      ).hasMatch(navPath)) {
        continue;
      }
      if (href.contains('chapter') || href.contains('/ch-')) continue;

      // Skip navigation/header/footer links
      var inNav = false;
      var cur = a.parent;
      while (cur != null) {
        final tag = (cur.localName ?? '').toLowerCase();
        if (tag == 'body' || tag == 'html') break;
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
      final resolvedHref = _normalizeUrl(href);
      if (resolvedHref.startsWith(_base) && !resolvedHref.contains('/chapter')) {
        _resolvedDetailUrls.putIfAbsent(id, () => resolvedHref);
      }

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
      final tl = title.toLowerCase();
      if (title.length <= 1 ||
          title.length > 140 ||
          RegExp(r'^[\d\s.#"\x27]+$').hasMatch(title) ||
          ignoredTitles.contains(tl) ||
          tl.startsWith('top ') ||
          tl.startsWith('most ')) {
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

      final gp = a.parent?.parent;
      final ggp = gp?.parent;
      final ggpText = (ggp != null && ggp.text.length < 800) ? ggp.text : '';
      final typeCtx = '${a.text} ${a.parent?.text ?? ''} ${gp?.text ?? ''} $ggpText';
      final inferredType = _inferMangaType(typeCtx);
      final cardContainer = (ggp != null && ggp.text.length < 800)
          ? ggp
          : ((gp != null && gp.text.length < 800) ? gp : (a.parent ?? a));
      final cardGenres = cardContainer
          .querySelectorAll(
            'a[href*="/genre"], a[href*="/tag"], a[href*="/theme"], [class*="genre"], [class*="tag"], span.whitespace-nowrap',
          )
          .map((e) => e.text.toString().trim())
          .where((s) =>
              s.isNotEmpty &&
              !s.startsWith('#') &&
              s.length >= 2 &&
              s.length < 36 &&
              !RegExp(r'^(?:\d+|chapter|ch\.|ongoing|completed|hiatus|manga|manhwa|manhua)$', caseSensitive: false).hasMatch(s) &&
              !RegExp(r'\d+\s*(?:d|h|m|w|y|day|hour|min|hari|jam)\s*ago', caseSensitive: false).hasMatch(s) &&
              !RegExp(r'[\u{1F1E6}-\u{1F1FF}]{2}', unicode: true).hasMatch(s))
          .cast<String>()
          .toSet()
          .toList();
      if ((title.contains('🔞') ||
              typeCtx.contains('🔞') ||
              RegExp(
                r'(?:18\+|r-?18|\b(?:nsfw|adult|mature|smut|hentai|ecchi|erotica|erotic|doujinshi|yaoi|yuri|uncensored)\b)',
                caseSensitive: false,
              ).hasMatch(typeCtx) ||
              (config.selectors['latestPath'] ?? '')
                  .toLowerCase()
                  .contains('nsfw')) &&
          !cardGenres.any((g) => g.toLowerCase() == 'nsfw')) {
        cardGenres.add('NSFW');
      }
      if (resolvedHref.startsWith(_base) && !resolvedHref.contains('/chapter')) {
        _resolvedDetailUrls.putIfAbsent(id, () => resolvedHref);
      }

      results.add(
        MangaSummary(
          id: id,
          sourceId: config.id,
          sourceName: config.name,
          title: title,
          coverUrl: coverUrl,
          latestChapter: chText,
          chapterNumber: chNum,
          mangaType: inferredType,
          langs: config.langs,
          genres: cardGenres,
          updatedAt: _extractCardUpdatedAt(cardContainer, now: parseNow),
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
            updatedAt: parseUpdatedAt(
              lastCh?['created_at'] ??
                  lastCh?['updated_at'] ??
                  entry['updated_at'] ??
                  entry['created_at'],
            ),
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
      final slugMatch = RegExp(
        r'(?:chapter|ch)[-_](\d+(?:\.\d+)?)(?=$|[^a-zA-Z0-9])',
        caseSensitive: false,
      ).firstMatch(href);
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


  List<String> _extractPageImgs(List<dynamic> imgs) {
    final urls = imgs
        .where((img) {
          if (_isNavOrAd(img)) return false;
          final parent = img.parent;
          if (parent != null &&
              (parent.localName ?? '').toString().toLowerCase() == 'a') {
            final href = (parent.attributes['href'] ?? '').toString().trim();
            if (href.startsWith('http') && !_isSameHostOrRelative(href)) {
              return false;
            }
            if (href.isNotEmpty && !href.startsWith('#')) {
              final lowerHref = href.toLowerCase();
              final isImgHref = RegExp(
                r'\.(?:webp|jpg|jpeg|png|avif|gif)(?:\?|$)',
              ).hasMatch(lowerHref);
              final isPagerHref = RegExp(
                r'(?:/p/\d+|/\d+/?$|[?&](?:page|p)=\d+|/read(?:er)?(?:/|$))',
              ).hasMatch(lowerHref);
              if (!isImgHref && !isPagerHref) {
                return false;
              }
            }
          }
          return true;
        })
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
                .toString()
                .trim();
            if (srcset.isNotEmpty) {
              rawSrc = srcset.split(',').first.trim().split(' ').first.trim();
            } else if (rawSrc != null && rawSrc.trim().startsWith('data:image/')) {
              rawSrc = '';
            }
          }
          return _normalizeUrl(rawSrc);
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
    if (urls.any((u) => u.contains('path=%2Fmangas%2F'))) {
      return urls.where((u) => !u.contains('path=%2Fmanga_images%2F')).toList();
    }
    return urls;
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


  void _discoverSortsFromDoc(dynamic doc) {
    if (_discoveredSortUrls.isEmpty) {
      for (final a in doc.querySelectorAll(
        'a[href*="sort="], a[href*="order="], a[href*="orderby="]',
      )) {
        final href = (a.attributes['href'] ?? '').trim();
        if (href.isEmpty || !_isSameHostOrRelative(href)) continue;
        final full = _normalizeUrl(href);
        final uri = Uri.tryParse(full);
        if (uri == null || !uri.hasQuery) continue;
        final rel = uri.path.replaceFirst(RegExp(r'^/+'), '');
        final pathWithQuery =
            rel.isNotEmpty ? '$rel?${uri.query}' : '?${uri.query}';
        final label = '${a.text} ${uri.query}'.toLowerCase();
        if (RegExp(r'pop|view|hot|rating|top|follow').hasMatch(label)) {
          _discoveredSortUrls.putIfAbsent('Most Popular', () => pathWithQuery);
        } else if (RegExp(r'latest|newest|\bnew\b|update|recent|terbaru')
            .hasMatch(label)) {
          _discoveredSortUrls.putIfAbsent('Last Updated', () => pathWithQuery);
        } else if (RegExp(r'\ba-z\b|alphabet|title').hasMatch(label)) {
          _discoveredSortUrls.putIfAbsent('A-Z', () => pathWithQuery);
        }
      }
    }
    if (_discoveredTypeUrls.length < 3) {
      for (final a in doc.querySelectorAll(
        'a[href*="type="], a[href*="type["], a[href*="type%5B"], a[href*="type%5b"], a[href*="tipe="], a[href*="format="], a[href*="/type/"], a[href*="/tipe/"], a[href*="/latest/"], a[href*="/manga/"], a[href*="/manhwa/"], a[href*="/manhua/"]',
      )) {
        final href = (a.attributes['href'] ?? '').trim();
        if (href.isEmpty || !_isSameHostOrRelative(href)) continue;
        final full = _normalizeUrl(href);
        final uri = Uri.tryParse(full);
        if (uri == null) continue;
        final rel = uri.path.replaceFirst(RegExp(r'^/+'), '');
        final pathWithQuery = uri.hasQuery
            ? (rel.isNotEmpty ? '$rel?${uri.query}' : '?${uri.query}')
            : rel;
        final textLower = a.text.toString().trim().toLowerCase();
        final pathLower = pathWithQuery.toLowerCase();
        if (textLower == 'manga' ||
            textLower == 'komik manga' ||
            RegExp(r'(?:type|tipe|format)(?:\[\d*\]|%5b\d*%5d)?=manga(?:&|$)')
                .hasMatch(pathLower) ||
            RegExp(r'(?:^|/)(?:type|tipe|format)/manga/?$').hasMatch(pathLower)) {
          _discoveredTypeUrls.putIfAbsent('Manga', () => pathWithQuery);
        } else if (textLower == 'manhwa' ||
            textLower == 'komik manhwa' ||
            RegExp(r'(?:type|tipe|format)(?:\[\d*\]|%5b\d*%5d)?=manhwa(?:&|$)')
                .hasMatch(pathLower) ||
            RegExp(r'(?:^|/)(?:type|tipe|format)/manhwa/?$')
                .hasMatch(pathLower)) {
          _discoveredTypeUrls.putIfAbsent('Manhwa', () => pathWithQuery);
        } else if (textLower == 'manhua' ||
            textLower == 'komik manhua' ||
            RegExp(r'(?:type|tipe|format)(?:\[\d*\]|%5b\d*%5d)?=manhua(?:&|$)')
                .hasMatch(pathLower) ||
            RegExp(r'(?:^|/)(?:type|tipe|format)/manhua/?$')
                .hasMatch(pathLower)) {
          _discoveredTypeUrls.putIfAbsent('Manhua', () => pathWithQuery);
        }
      }
      if (_discoveredTypeUrls.length < 3) {
        final basePath = (config.selectors['latestPath'] ?? '')
            .replaceFirst(RegExp(r'^/+'), '')
            .split('?')
            .first;
        final prefix = basePath.isNotEmpty
            ? basePath
            : (config.preset == SitePreset.mangaStream ||
                    config.preset == SitePreset.madara
                ? 'manga'
                : '');
        for (final el in doc.querySelectorAll(
          'input[name*="type"][value], select[name*="type"] option[value]',
        )) {
          final val = (el.attributes['value'] ?? '').trim();
          final valLower = val.toLowerCase();
          final inputName =
              (el.attributes['name'] ?? el.parent?.attributes['name'] ?? 'type')
                  .trim();
          final param = inputName.endsWith('[]')
              ? '${inputName.substring(0, inputName.length - 2)}%5B0%5D'
              : inputName;
          final query = '$prefix?$param=${Uri.encodeQueryComponent(val)}';
          if (valLower == 'manga') {
            _discoveredTypeUrls.putIfAbsent('Manga', () => query);
          } else if (valLower == 'manhwa') {
            _discoveredTypeUrls.putIfAbsent('Manhwa', () => query);
          } else if (valLower == 'manhua') {
            _discoveredTypeUrls.putIfAbsent('Manhua', () => query);
          }
        }
      }
    }
  }

  String _buildCustomLatestUrl(String customLatest, int page) {
    final clean = customLatest.replaceFirst(RegExp(r'^/+'), '');
    if (clean.contains('{page}')) {
      return '$_base/${clean.replaceAll('{page}', page.toString())}';
    }
    if (page <= 1) {
      return '$_base/$clean';
    }
    if (clean.contains('?')) {
      final hasPage = RegExp(r'(?:^|[?&])(page|p)=\d*', caseSensitive: false)
          .hasMatch(clean);
      if (hasPage) {
        final updated = clean.replaceFirstMapped(
          RegExp(r'([?&])(page|p)=\d*', caseSensitive: false),
          (m) => '${m.group(1)}${m.group(2)}=$page',
        );
        return '$_base/$updated';
      }
      return '$_base/$clean&page=$page';
    }
    return '$_base/$clean/page/$page/';
  }

  String _buildCustomSearchUrl(String customSearch, String encodedQuery, int page) {
    final clean = customSearch.replaceFirst(RegExp(r'^/+'), '');
    var path = clean.replaceAll('{query}', encodedQuery);
    if (path.contains('{page}')) {
      path = path.replaceAll('{page}', page.toString());
    } else if (page > 1) {
      path = path.contains('?') ? '$path&page=$page' : '$path/page/$page/';
    }
    return '$_base/$path';
  }

  List<MangaSummary> _parseComixInitialDataCards(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return const [];
      final queries = decoded['queries'];
      if (queries is! Map<String, dynamic>) return const [];

      final results = <MangaSummary>[];
      final seen = <String>{};
      void addEntry(Map<String, dynamic> item) {
        final title = (item['title'] ?? '').toString().trim();
        final rawUrl = (item['url'] ?? '').toString().trim();
        if (title.isEmpty || rawUrl.isEmpty) return;
        final id = _slug(rawUrl);
        if (id.isEmpty || !seen.add(id)) return;
        final fullUrl = _normalizeUrl(rawUrl);
        if (fullUrl.startsWith(_base)) {
          _resolvedDetailUrls.putIfAbsent(id, () => fullUrl);
        }

        final poster = item['poster'] as Map<String, dynamic>?;
        final coverUrl = _normalizeUrl(
          (poster?['large'] ?? poster?['medium'] ?? poster?['small'])
              ?.toString(),
        );
        final latestNum = item['latestChapter'];
        final chNum = (latestNum is num)
            ? latestNum.toDouble()
            : double.tryParse(latestNum?.toString() ?? '') ?? 0.0;
        final latestLabel = chNum > 0
            ? 'Chapter ${chNum == chNum.roundToDouble() ? chNum.toInt() : chNum}'
            : null;
        final rawType = (item['type'] ?? '').toString().trim();
        final mangaType = rawType.isNotEmpty
            ? '${rawType[0].toUpperCase()}${rawType.substring(1).toLowerCase()}'
            : 'Unknown';
        final altTitles = (item['altTitles'] as List<dynamic>? ?? [])
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList();
        final rating = (item['contentRating'] ?? '').toString().toLowerCase();
        final genres = <String>[
          if (rating == 'erotica' || rating == 'pornographic' || rating == 'nsfw')
            'NSFW',
        ];
        results.add(
          MangaSummary(
            id: id,
            sourceId: config.id,
            sourceName: config.name,
            title: title,
            coverUrl: coverUrl,
            latestChapter: latestLabel,
            chapterNumber: chNum,
            mangaType: mangaType,
            langs: config.langs,
            altTitles: altTitles,
            genres: genres,
            updatedAt: parseUpdatedAt(
              item['updatedAt'] ?? item['updated_at'] ?? item['createdAt'],
            ),
          ),
        );
      }

      for (final val in queries.values) {
        if (val is List) {
          for (final e in val.whereType<Map<String, dynamic>>()) {
            addEntry(e);
          }
        } else if (val is Map<String, dynamic> && val['items'] is List) {
          for (final e in (val['items'] as List).whereType<Map<String, dynamic>>()) {
            addEntry(e);
          }
        }
      }
      return results;
    } catch (_) {
      return const [];
    }
  }

  ({
    String title,
    String coverUrl,
    String synopsis,
    String mangaType,
    List<String> genres,
  })? _parseComixInitialDataDetail(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return null;
      final queries = decoded['queries'];
      if (queries is! Map<String, dynamic>) return null;
      Map<String, dynamic>? detail;
      for (final entry in queries.entries) {
        if (entry.key.contains('"detail"') && entry.value is Map<String, dynamic>) {
          detail = entry.value as Map<String, dynamic>;
          break;
        }
      }
      if (detail == null) return null;
      final title = (detail['title'] ?? '').toString().trim();
      final poster = detail['poster'] as Map<String, dynamic>?;
      final coverUrl = _normalizeUrl(
        (poster?['large'] ?? poster?['medium'] ?? poster?['small'])?.toString(),
      );
      final synopsis = (detail['synopsis'] ?? '').toString().trim();
      final rawType = (detail['type'] ?? '').toString().trim();
      final mangaType = rawType.isNotEmpty ? _inferMangaType(rawType) : 'Unknown';
      final genres = <String>{};
      for (final key in const ['genres', 'demographics', 'tags']) {
        final list = detail[key];
        if (list is List) {
          for (final item in list.whereType<Map<String, dynamic>>()) {
            final t = (item['title'] ?? '').toString().trim();
            if (t.isNotEmpty) genres.add(t);
          }
        }
      }
      final rating = (detail['contentRating'] ?? '').toString().toLowerCase();
      if (rating == 'erotica' || rating == 'pornographic' || rating == 'nsfw') {
        genres.add('NSFW');
      }
      return (
        title: title,
        coverUrl: coverUrl,
        synopsis: synopsis,
        mangaType: mangaType,
        genres: genres.take(20).toList(),
      );
    } catch (_) {
      return null;
    }
  }

}
