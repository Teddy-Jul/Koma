import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../engine/custom_source.dart';
import '../engine/manga_source.dart';
import '../models/manga.dart';
import '../services/api_client.dart';
import '../services/local_db.dart';
import 'reader_screen.dart';
import 'similar_series_screen.dart';
import 'webview_screen.dart';

class MangaDetailScreen extends StatefulWidget {
  final String sourceId;
  final String mangaId;
  final String initialTitle;
  final String initialCover;
  final List<SourceMatch> alternatives;
  final List<String> langs;

  const MangaDetailScreen({
    super.key,
    required this.sourceId,
    required this.mangaId,
    required this.initialTitle,
    required this.initialCover,
    this.alternatives = const [],
    this.langs = const ['id', 'en'],
  });

  @override
  State<MangaDetailScreen> createState() => _MangaDetailScreenState();
}

class _MangaDetailScreenState extends State<MangaDetailScreen> {
  late String _activeSourceId;
  late String _activeMangaId;
  late List<SourceMatch> _alternatives;
  MangaDetail? _detail;
  HistoryItem? _history;
  Map<String, int> _readChapterTimestamps = {};
  bool _chaptersNewestFirst = true;
  bool _sequentialNumbering = false;
  bool _loading = true;
  bool _refreshing = false;
  bool _streamingChapters = false;
  int _loadGen = 0;
  final Set<String> _failedSources = {};
  final Map<String, int> _altChapterCounts = {};
  bool _bookmarked = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _activeSourceId = widget.sourceId;
    _activeMangaId = widget.mangaId;
    _alternatives = List<SourceMatch>.from(widget.alternatives);
    LocalDb.instance.getSetting('chapter_numbering', 'source').then((val) {
      if (mounted && val == 'sequential') {
        setState(() => _sequentialNumbering = true);
      }
    });
    _load();
  }

  MangaDetail _mergeDetailChapters(MangaDetail incoming, MangaDetail? existing) {
    if (existing == null || existing.chapters.isEmpty) return incoming;
    final byId = <String, ChapterSummary>{
      for (final ch in existing.chapters) ch.id: ch,
      for (final ch in incoming.chapters) ch.id: ch,
    };
    final merged = byId.values.toList()
      ..sort((a, b) {
        final na = double.tryParse(a.number) ?? -1;
        final nb = double.tryParse(b.number) ?? -1;
        return nb.compareTo(na);
      });
    return MangaDetail(
      id: incoming.id,
      sourceId: incoming.sourceId,
      sourceName: incoming.sourceName,
      title: incoming.title,
      coverUrl: incoming.coverUrl,
      mangaType: incoming.mangaType,
      status: incoming.status,
      author: incoming.author,
      description: incoming.description,
      genres: incoming.genres,
      chapters: merged,
    );
  }

  Future<void> _load({bool forceRefresh = false}) async {
    final gen = ++_loadGen;
    final previousDetail = forceRefresh ? _detail : null;
    setState(() {
      if (_detail == null) {
        _loading = true;
      } else {
        _refreshing = true;
      }
      _streamingChapters = false;
      _error = null;
    });
    try {
      final detail = await ApiClient.instance
          .getMangaDetail(
        sourceId: _activeSourceId,
        mangaId: _activeMangaId,
        langs: widget.langs,
        forceRefresh: forceRefresh,
        onChaptersUpdated: (partial) {
          if (mounted && gen == _loadGen) {
            final merged = _mergeDetailChapters(partial, previousDetail);
            setState(() {
              _detail = merged;
              _streamingChapters = true;
            });
            Future<void>.delayed(const Duration(seconds: 2), () {
              if (mounted &&
                  gen == _loadGen &&
                  _detail?.chapters.length == merged.chapters.length) {
                setState(() => _streamingChapters = false);
              }
            });
          }
        },
      )
          .timeout(const Duration(seconds: 25));
      if (!mounted || gen != _loadGen) return;
      final isBm = await LocalDb.instance.isBookmarked(
        _activeSourceId,
        _activeMangaId,
      );
      final hist = await LocalDb.instance.getHistoryForManga(
        _activeSourceId,
        _activeMangaId,
      );
      final readTimestamps = await LocalDb.instance.getReadChapterTimestamps(
        _activeSourceId,
        _activeMangaId,
      );
      if (mounted && gen == _loadGen) {
        final merged = _mergeDetailChapters(detail, previousDetail);
        setState(() {
          _detail = merged;
          _altChapterCounts['$_activeSourceId|$_activeMangaId'] =
              merged.chapters.length;
          _bookmarked = isBm;
          _history = hist;
          _readChapterTimestamps = readTimestamps;
          _loading = false;
          _refreshing = false;
        });
        _loadCachedAltCounts(widget.langs);
        if (isBm && detail.chapters.isNotEmpty) {
          final latest = detail.chapters.first;
          final latestNum = double.tryParse(latest.number) ?? 0.0;
          await LocalDb.instance.upsertBookmark(
            BookmarkItem(
              mangaId: detail.id,
              sourceId: detail.sourceId,
              sourceName: detail.sourceName,
              title: detail.title,
              coverUrl: detail.coverUrl,
              lastKnownChapter: 'Ch. ${latest.number}',
              lastChapterNumber: latestNum,
              updatedAt: DateTime.now().millisecondsSinceEpoch,
            ),
          );
        }
        _refreshCrossSourceMatches(detail);
      }
    } catch (e) {
      _failedSources.add(_activeSourceId);
      final fallback = _alternatives.cast<SourceMatch?>().firstWhere(
            (alt) => alt != null && !_failedSources.contains(alt.sourceId),
            orElse: () => null,
          );
      if (fallback != null && mounted && gen == _loadGen) {
        final failedId = _activeSourceId;
        _activeSourceId = fallback.sourceId;
        _activeMangaId = fallback.mangaId;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '$failedId unavailable, switched to ${fallback.sourceName}',
            ),
          ),
        );
        _load();
        return;
      }
      if (mounted && gen == _loadGen) {
        setState(() {
          _error = e.toString();
          _loading = false;
          _refreshing = false;
        });
      }
    }
  }

  void _openSimilarSeries() {
    final detail = _detail;
    if (detail == null) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SimilarSeriesScreen(
          title: detail.title,
          sourceId: _activeSourceId,
          genres: detail.genres,
        ),
      ),
    );
  }

  Future<void> _loadCachedAltCounts(List<String> langs) async {
    for (final alt in _alternatives) {
      final key = '${alt.sourceId}|${alt.mangaId}';
      if (_altChapterCounts.containsKey(key)) continue;
      final cached = await LocalDb.instance.getCachedMangaDetail(
        alt.sourceId,
        alt.mangaId,
        langs,
      );
      if (cached != null && mounted) {
        setState(() => _altChapterCounts[key] = cached.chapters.length);
      }
    }
  }

  Future<void> _openInWebView() async {
    await SourceRegistry.instance.init();
    final src = SourceRegistry.instance.get(_activeSourceId);
    if (src is! CustomSiteSource) return;
    final url = src.resolveDetailUrl(_activeMangaId);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => WebViewScreen(
          url: url,
          title: _detail?.title ?? widget.initialTitle,
        ),
      ),
    );
  }

  Future<void> _toggleBookmark() async {
    final d = _detail;
    if (d == null) return;
    if (_bookmarked) {
      await LocalDb.instance.removeBookmark(d.sourceId, d.id);
      setState(() => _bookmarked = false);
    } else {
      if (await LocalDb.instance.isSourceIncognito(d.sourceId)) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Incognito mode is ON for ${d.sourceName}. Bookmarks are disabled.',
              ),
            ),
          );
        }
        return;
      }
      final latest = d.chapters.isNotEmpty ? d.chapters.first : null;
      final latestNum =
          latest != null ? (double.tryParse(latest.number) ?? 0.0) : 0.0;
      await LocalDb.instance.upsertBookmark(
        BookmarkItem(
          mangaId: d.id,
          sourceId: d.sourceId,
          sourceName: d.sourceName,
          title: d.title,
          coverUrl: d.coverUrl,
          lastKnownChapter: latest != null ? 'Ch. ${latest.number}' : null,
          lastChapterNumber: latestNum,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      setState(() => _bookmarked = true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Bookmarked! You will be notified on new chapters.'),
          ),
        );
      }
    }
  }

  Future<void> _refreshCrossSourceMatches(MangaDetail detail) async {
    final found = await ApiClient.instance.findCrossSourceMatches(
      title: detail.title,
      langs: widget.langs,
    );
    if (!mounted || found.isEmpty) return;

    final bySource = <String, SourceMatch>{
      for (final m in _alternatives) m.sourceId: m,
    };
    for (final m in found) {
      bySource.putIfAbsent(m.sourceId, () => m);
    }
    // Ensure active source is included with accurate latest chapter count
    final topCh = detail.chapters.isNotEmpty ? detail.chapters.first : null;
    final topNum = topCh != null ? (double.tryParse(topCh.number) ?? 0.0) : 0.0;
    bySource[detail.sourceId] = SourceMatch(
      sourceId: detail.sourceId,
      sourceName: detail.sourceName,
      mangaId: detail.id,
      latestChapter: topCh != null ? 'Chapter ${topCh.number}' : null,
      chapterNumber: topNum,
    );

    final merged = bySource.values.toList()
      ..sort((a, b) => b.chapterNumber.compareTo(a.chapterNumber));
    setState(() => _alternatives = merged);
  }

  ChapterSummary _earliestChapter(List<ChapterSummary> chapters) {
    return chapters.reduce((a, b) {
      final na = double.tryParse(a.number) ?? double.infinity;
      final nb = double.tryParse(b.number) ?? double.infinity;
      return na <= nb ? a : b;
    });
  }

  ChapterSummary _targetReadChapter(List<ChapterSummary> chapters) {
    if (_history != null) {
      for (final ch in chapters) {
        if (ch.id == _history!.chapterId) return ch;
      }
    }
    return _earliestChapter(chapters);
  }

  Future<void> _showChapterActions(
    ChapterSummary ch,
    List<ChapterSummary> allChapters,
    bool isRead,
  ) async {
    final d = _detail;
    if (d == null) return;
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(isRead ? Icons.visibility_off : Icons.check),
              title: Text(isRead ? 'Mark as unread' : 'Mark as read'),
              onTap: () => Navigator.of(ctx).pop(isRead ? 'unread' : 'read'),
            ),
            ListTile(
              leading: const Icon(Icons.done_all),
              title: const Text('Mark all previous chapters as read'),
              onTap: () => Navigator.of(ctx).pop('mark_prev'),
            ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;

    if (action == 'read') {
      await LocalDb.instance.markChapterRead(d.sourceId, d.id, ch.id);
      setState(() => _readChapterTimestamps[ch.id] = DateTime.now().millisecondsSinceEpoch);
    } else if (action == 'unread') {
      await LocalDb.instance.markChapterUnread(d.sourceId, d.id, ch.id);
      setState(() => _readChapterTimestamps.remove(ch.id));
    } else if (action == 'mark_prev') {
      final targetNum = double.tryParse(ch.number) ?? 0.0;
      final prevIds = allChapters
          .where((c) => (double.tryParse(c.number) ?? 0.0) <= targetNum)
          .map((c) => c.id)
          .toList();
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Mark previous as read?'),
          content: Text(
            'Mark ${prevIds.length} chapters up to Chapter ${ch.number} as read?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Confirm'),
            ),
          ],
        ),
      );
      if (confirmed == true && mounted) {
        await LocalDb.instance.markChaptersRead(d.sourceId, d.id, prevIds);
        final now = DateTime.now().millisecondsSinceEpoch;
        if (mounted) {
          setState(() {
            for (final id in prevIds) {
              _readChapterTimestamps[id] = now;
            }
          });
        }
      }
    }
  }

  Future<void> _openChapter(ChapterSummary ch) async {
    final d = _detail;
    if (d == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ReaderScreen(
          sourceId: d.sourceId,
          sourceName: d.sourceName,
          mangaId: d.id,
          mangaTitle: d.title,
          coverUrl: d.coverUrl,
          chapter: ch,
          allChapters: d.chapters,
        ),
      ),
    );
    final hist = await LocalDb.instance.getHistoryForManga(d.sourceId, d.id);
    final readTimestamps =
        await LocalDb.instance.getReadChapterTimestamps(d.sourceId, d.id);
    if (mounted) {
      setState(() {
        _history = hist;
        _readChapterTimestamps = readTimestamps;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cover = _detail?.coverUrl.isNotEmpty == true
        ? _detail!.coverUrl
        : widget.initialCover;

    final rawTitle = _detail?.title ?? widget.initialTitle;
    final displayTitle = (rawTitle.contains('title_no=') ||
            (rawTitle.contains('/') && widget.initialTitle.isNotEmpty))
        ? widget.initialTitle
        : rawTitle;

    return Scaffold(
      appBar: AppBar(
        title: Text(displayTitle),
        actions: [
          IconButton(
            icon: const Icon(Icons.public),
            tooltip: 'Open in WebView',
            onPressed: _openInWebView,
          ),
          IconButton(
            icon: _refreshing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
            tooltip: 'Refresh Chapters',
            onPressed:
                (_loading || _refreshing) ? null : () => _load(forceRefresh: true),
          ),
          IconButton(
            icon: Icon(_bookmarked ? Icons.bookmark : Icons.bookmark_border),
            onPressed: _detail == null ? null : _toggleBookmark,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: () => _load(forceRefresh: true),
                          child: const Text('Retry'),
                        ),
                        if (_alternatives.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          const Text(
                            'Try another source:',
                            style: TextStyle(fontSize: 12, color: Colors.grey),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            alignment: WrapAlignment.center,
                            children: _alternatives
                                .where((a) => a.sourceId != _activeSourceId)
                                .map(
                                  (alt) => ActionChip(
                                    label: Text(alt.sourceName),
                                    onPressed: () {
                                      setState(() {
                                        _activeSourceId = alt.sourceId;
                                        _activeMangaId = alt.mangaId;
                                      });
                                      _load();
                                    },
                                  ),
                                )
                                .toList(),
                          ),
                        ],
                      ],
                    ),
                  ),
                )
              : _buildDetail(cover),
    );
  }

  Widget _buildDetail(String coverUrl) {
    final d = _detail!;
    final headers = ApiClient.instance.imageHeadersFor(_activeSourceId);
    return RefreshIndicator(
      onRefresh: () => _load(forceRefresh: true),
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 110,
                height: 158,
                child: coverUrl.isNotEmpty
                    ? CachedNetworkImage(
                        imageUrl: coverUrl,
                        httpHeaders: headers,
                        fit: BoxFit.cover,
                        errorWidget: (_, __, ___) =>
                            const Icon(Icons.broken_image),
                      )
                    : Container(color: Colors.black26),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    (d.title.contains('title_no=') ||
                            (d.title.contains('/') &&
                                widget.initialTitle.isNotEmpty))
                        ? widget.initialTitle
                        : d.title,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text('Source: ${d.sourceName}'),
                  if (d.author != null) Text('Author: ${d.author}'),
                  if (d.status != null) Text('Status: ${d.status}'),
                  const SizedBox(height: 10),
                  if (d.chapters.isNotEmpty)
                    FilledButton.icon(
                      onPressed: () =>
                          _openChapter(_targetReadChapter(d.chapters)),
                      icon: const Icon(Icons.play_arrow),
                      label: Text(
                        _history != null
                            ? 'Continue Ch. ${_history!.chapterNumber}'
                            : 'Start Reading',
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        if (_alternatives.length > 1) ...[
          const SizedBox(height: 14),
          const Text(
            'Compare Sources (Switch Website)',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: _alternatives.map((alt) {
              final selected = alt.sourceId == _activeSourceId &&
                  alt.mangaId == _activeMangaId;
              final count = _altChapterCounts['${alt.sourceId}|${alt.mangaId}'];
              final chText = alt.latestChapter ?? '?';
              return ChoiceChip(
                label: Text(
                  count != null
                      ? '${alt.sourceName} ($chText • $count ch)'
                      : '${alt.sourceName} ($chText)',
                ),
                selected: selected,
                onSelected: (_) {
                  if (selected) return;
                  setState(() {
                    _activeSourceId = alt.sourceId;
                    _activeMangaId = alt.mangaId;
                  });
                  _load();
                },
              );
            }).toList(),
          ),
        ],
        const SizedBox(height: 14),
        Text(d.description, style: const TextStyle(height: 1.4)),
        if (d.genres.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: d.genres
                .take(12)
                .map((g) => Chip(
                      label: Text(g, style: const TextStyle(fontSize: 11)),
                      visualDensity: VisualDensity.compact,
                    ))
                .toList(),
          ),
        ],
        const SizedBox(height: 14),
        OutlinedButton.icon(
          onPressed: _openSimilarSeries,
          icon: const Icon(Icons.auto_awesome, size: 18),
          label: const Text('Similar / Readers Also Like'),
        ),
        const Divider(height: 28),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Text(
                  (d.chapters.length == 1 &&
                          ((d.chapters.first.title ?? '')
                                  .toLowerCase()
                                  .startsWith('single issue') ||
                              (d.chapters.first.title ?? '')
                                  .toLowerCase()
                                  .startsWith('oneshot')))
                      ? (d.chapters.first.title ?? 'Single Issue')
                      : 'Chapters (${d.chapters.length})',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                if (_streamingChapters || _refreshing) ...[
                  const SizedBox(width: 8),
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ],
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton.icon(
                  onPressed: () {
                    final next = !_sequentialNumbering;
                    setState(() => _sequentialNumbering = next);
                    LocalDb.instance
                        .setSetting(
                          'chapter_numbering',
                          next ? 'sequential' : 'source',
                        )
                        .ignore();
                  },
                  icon: const Icon(Icons.format_list_numbered, size: 18),
                  label: Text(_sequentialNumbering ? '1..N' : 'Source'),
                ),
                TextButton.icon(
                  onPressed: () => setState(
                    () => _chaptersNewestFirst = !_chaptersNewestFirst,
                  ),
                  icon: const Icon(Icons.swap_vert, size: 18),
                  label: Text(_chaptersNewestFirst ? 'Newest' : 'Oldest'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 8),
        ...(() {
          final asc = List<ChapterSummary>.from(d.chapters)
            ..sort((a, b) {
              final na = double.tryParse(a.number) ?? 0.0;
              final nb = double.tryParse(b.number) ?? 0.0;
              return na.compareTo(nb);
            });
          final seqById = <String, int>{
            for (var i = 0; i < asc.length; i++) asc[i].id: i + 1,
          };
          final sorted = _chaptersNewestFirst ? asc.reversed.toList() : asc;

          Widget buildMissingRow(int count) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Divider(
                      color: Colors.amber.withValues(alpha: 0.35),
                      thickness: 1,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Text(
                      'Missing $count chapter${count == 1 ? '' : 's'}',
                      style: TextStyle(
                        fontSize: 12,
                        fontStyle: FontStyle.italic,
                        color: Colors.amber.shade300,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Divider(
                      color: Colors.amber.withValues(alpha: 0.35),
                      thickness: 1,
                    ),
                  ),
                ],
              ),
            );
          }

          Widget buildChapterTile(ChapterSummary ch) {
            final seqNum = seqById[ch.id];
            final baseLabel = _sequentialNumbering && seqNum != null
                ? 'Chapter $seqNum'
                : 'Chapter ${ch.number}';
            final useAuthorTitle = ch.id.contains('episode_no=') &&
                ch.title != null &&
                ch.title!.trim().isNotEmpty;
            final extra = (!useAuthorTitle &&
                    ch.title != null &&
                    ch.title!.trim().isNotEmpty &&
                    ch.title!.trim().toLowerCase() !=
                        'chapter ${ch.number}'.toLowerCase())
                ? ' - ${ch.title}'
                : '';
            final displayTitle =
                useAuthorTitle ? ch.title!.trim() : '$baseLabel$extra';
            final readAt = _readChapterTimestamps[ch.id] ??
                (_history?.chapterId == ch.id ? _history!.readAt : null);
            final isRead = readAt != null;
            final readLabel = (readAt != null && readAt > 0)
                ? 'Read ${LocalDb.formatReadAt(readAt)}'
                : null;
            final origLabel = (_sequentialNumbering &&
                    seqNum != null &&
                    ch.number != seqNum.toString())
                ? 'Src #${ch.number}'
                : null;
            return ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                displayTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: isRead ? TextStyle(color: Colors.grey.shade500) : null,
              ),
              subtitle: (ch.lang != null ||
                      ch.releasedAt != null ||
                      readLabel != null ||
                      origLabel != null)
                  ? Text(
                      [
                        if (ch.lang != null) ch.lang!.toUpperCase(),
                        if (origLabel != null) origLabel,
                        if (ch.releasedAt != null) ch.releasedAt!,
                        if (readLabel != null) readLabel,
                      ].join(' • '),
                      style: TextStyle(
                        fontSize: 12,
                        color: isRead ? Colors.grey.shade600 : null,
                      ),
                    )
                  : null,
              trailing: Icon(
                isRead ? Icons.check : Icons.chevron_right,
                color: isRead ? Colors.grey.shade600 : null,
                size: isRead ? 18 : null,
              ),
              onTap: () => _openChapter(ch),
              onLongPress: () => _showChapterActions(ch, d.chapters, isRead),
            );
          }

          final widgets = <Widget>[];
          if (_sequentialNumbering || sorted.isEmpty) {
            for (final ch in sorted) {
              widgets.add(buildChapterTile(ch));
            }
            return widgets;
          }

          int? intPart(ChapterSummary ch) {
            final n = double.tryParse(ch.number);
            if (n == null || n <= 0) return null;
            return n.floor();
          }

          if (!_chaptersNewestFirst) {
            final firstInt = intPart(sorted.first);
            if (firstInt != null && firstInt > 1) {
              widgets.add(buildMissingRow(firstInt - 1));
            }
          }
          int? prevInt;
          for (final ch in sorted) {
            final curInt = intPart(ch);
            if (prevInt != null && curInt != null) {
              final gap = (_chaptersNewestFirst
                      ? prevInt - curInt
                      : curInt - prevInt) -
                  1;
              if (gap > 0) {
                widgets.add(buildMissingRow(gap));
              }
            }
            widgets.add(buildChapterTile(ch));
            if (curInt != null) prevInt = curInt;
          }
          if (_chaptersNewestFirst) {
            final lastInt = intPart(sorted.last);
            if (lastInt != null && lastInt > 1) {
              widgets.add(buildMissingRow(lastInt - 1));
            }
          }
          return widgets;
        })(),
      ],
      ),
    );
  }
}
