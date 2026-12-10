import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../models/manga.dart';
import '../services/api_client.dart';
import '../services/local_db.dart';
import 'reader_screen.dart';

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
  Set<String> _readChapterIds = {};
  bool _chaptersNewestFirst = true;
  bool _loading = true;
  bool _bookmarked = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _activeSourceId = widget.sourceId;
    _activeMangaId = widget.mangaId;
    _alternatives = List<SourceMatch>.from(widget.alternatives);
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final detail = await ApiClient.instance.getMangaDetail(
        sourceId: _activeSourceId,
        mangaId: _activeMangaId,
        langs: widget.langs,
      );
      final isBm = await LocalDb.instance.isBookmarked(
        _activeSourceId,
        _activeMangaId,
      );
      final hist = await LocalDb.instance.getHistoryForManga(
        _activeSourceId,
        _activeMangaId,
      );
      final readIds = await LocalDb.instance.getReadChapterIds(
        _activeSourceId,
        _activeMangaId,
      );
      if (mounted) {
        setState(() {
          _detail = detail;
          _bookmarked = isBm;
          _history = hist;
          _readChapterIds = readIds;
          _loading = false;
        });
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
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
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
      setState(() => _readChapterIds.add(ch.id));
    } else if (action == 'unread') {
      await LocalDb.instance.markChapterUnread(d.sourceId, d.id, ch.id);
      setState(() => _readChapterIds.remove(ch.id));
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
        setState(() => _readChapterIds.addAll(prevIds));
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
    final readIds = await LocalDb.instance.getReadChapterIds(d.sourceId, d.id);
    if (mounted) {
      setState(() {
        _history = hist;
        _readChapterIds = readIds;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cover = _detail?.coverUrl.isNotEmpty == true
        ? _detail!.coverUrl
        : widget.initialCover;

    return Scaffold(
      appBar: AppBar(
        title: Text(_detail?.title ?? widget.initialTitle),
        actions: [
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
                          onPressed: _load,
                          child: const Text('Retry'),
                        ),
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
    return ListView(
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
                    d.title,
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
              return ChoiceChip(
                label: Text(
                  '${alt.sourceName} (${alt.latestChapter ?? "?"})',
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
        const Divider(height: 28),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Chapters (${d.chapters.length})',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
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
        const SizedBox(height: 8),
        ...(() {
          final sorted = List<ChapterSummary>.from(d.chapters)
            ..sort((a, b) {
              final na = double.tryParse(a.number) ?? 0.0;
              final nb = double.tryParse(b.number) ?? 0.0;
              return _chaptersNewestFirst
                  ? nb.compareTo(na)
                  : na.compareTo(nb);
            });
          return sorted;
        })().map((ch) {
          final baseLabel = 'Chapter ${ch.number}';
          final extra = (ch.title != null &&
                  ch.title!.trim().isNotEmpty &&
                  ch.title!.trim().toLowerCase() != baseLabel.toLowerCase())
              ? ' - ${ch.title}'
              : '';
          final isRead =
              _readChapterIds.contains(ch.id) || _history?.chapterId == ch.id;
          return ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              '$baseLabel$extra',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: isRead ? TextStyle(color: Colors.grey.shade500) : null,
            ),
            subtitle: ch.releasedAt != null || ch.lang != null
                ? Text(
                    [
                      if (ch.lang != null) ch.lang!.toUpperCase(),
                      if (ch.releasedAt != null) ch.releasedAt!,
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
        }),
      ],
    );
  }
}
