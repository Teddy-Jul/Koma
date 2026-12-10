import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../engine/custom_source.dart';
import '../engine/manga_source.dart';
import '../models/manga.dart';
import '../services/api_client.dart';
import '../services/local_db.dart';
import 'webview_screen.dart';

class ReaderScreen extends StatefulWidget {
  final String sourceId;
  final String sourceName;
  final String mangaId;
  final String mangaTitle;
  final String coverUrl;
  final ChapterSummary chapter;
  final List<ChapterSummary> allChapters;

  const ReaderScreen({
    super.key,
    required this.sourceId,
    required this.sourceName,
    required this.mangaId,
    required this.mangaTitle,
    required this.coverUrl,
    required this.chapter,
    required this.allChapters,
  });

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  final ScrollController _scrollCtrl = ScrollController();
  late ChapterSummary _currentChapter;
  ChapterPages? _pages;
  bool _loading = true;
  bool _showOverlay = true;
  bool _verticalMode = true;
  bool _advancingChapter = false;
  String? _preloadedChapterId;
  String? _error;
  Map<String, int> _readChapterTimestamps = {};
  double _bottomOverscroll = 0.0;
  DateTime? _reachedBottomAt;

  @override
  void initState() {
    super.initState();
    _currentChapter = widget.chapter;
    _loadReaderMode();
    _loadPages();
  }

  Future<void> _loadReaderMode() async {
    final mode = await LocalDb.instance.getSetting('reader_mode', 'vertical');
    if (mounted) {
      setState(() => _verticalMode = mode != 'paged');
    }
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadPages() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    await LocalDb.instance.saveHistory(
      HistoryItem(
        mangaId: widget.mangaId,
        sourceId: widget.sourceId,
        sourceName: widget.sourceName,
        title: widget.mangaTitle,
        coverUrl: widget.coverUrl,
        chapterId: _currentChapter.id,
        chapterNumber: _currentChapter.number,
        readAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    final readTimestamps = await LocalDb.instance.getReadChapterTimestamps(
      widget.sourceId,
      widget.mangaId,
    );
    if (mounted) {
      setState(() => _readChapterTimestamps = readTimestamps);
    }

    try {
      final data = await ApiClient.instance
          .getChapterPages(
            sourceId: widget.sourceId,
            chapterId: _currentChapter.id,
            mangaId: widget.mangaId,
          )
          .timeout(const Duration(seconds: 25));

      if (mounted) {
        setState(() {
          _pages = data;
          _loading = false;
          _advancingChapter = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
          _advancingChapter = false;
        });
      }
    }
  }

  ChapterSummary? _adjacentChapter(int delta) {
    final sorted = List<ChapterSummary>.from(widget.allChapters)
      ..sort((a, b) {
        final na = double.tryParse(a.number) ?? 0.0;
        final nb = double.tryParse(b.number) ?? 0.0;
        return na.compareTo(nb);
      });
    final idx = sorted.indexWhere((c) => c.id == _currentChapter.id);
    if (idx == -1) return null;
    final targetIdx = idx + delta;
    if (targetIdx < 0 || targetIdx >= sorted.length) return null;
    return sorted[targetIdx];
  }

  void _preloadNextChapter() {
    final nextCh = _adjacentChapter(1);
    if (nextCh == null || _preloadedChapterId == nextCh.id) return;
    _preloadedChapterId = nextCh.id;
    ApiClient.instance
        .getChapterPages(
          sourceId: widget.sourceId,
          chapterId: nextCh.id,
          mangaId: widget.mangaId,
        )
        .ignore();
  }

  String _chapterLabel(ChapterSummary ch) {
    final title = ch.title?.trim() ?? '';
    return title.isNotEmpty ? title : 'Ch. ${ch.number}';
  }

  Future<void> _openInWebView() async {
    await SourceRegistry.instance.init();
    final src = SourceRegistry.instance.get(widget.sourceId);
    if (src is! CustomSiteSource) return;
    final url = src.resolveChapterUrl(_currentChapter.id);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => WebViewScreen(
          url: url,
          title: '${widget.mangaTitle} • ${_chapterLabel(_currentChapter)}',
        ),
      ),
    );
  }

  void _goToChapter(ChapterSummary target) {
    if (target.id == _currentChapter.id) return;
    setState(() {
      _currentChapter = target;
      _advancingChapter = true;
      _bottomOverscroll = 0.0;
      _reachedBottomAt = null;
    });
    if (_scrollCtrl.hasClients) _scrollCtrl.jumpTo(0);
    _loadPages();
  }

  void _goRelativeChapter(int delta) {
    final target = _adjacentChapter(delta);
    if (target == null) return;
    _goToChapter(target);
  }

  void _showChapterPicker() {
    final sorted = List<ChapterSummary>.from(widget.allChapters)
      ..sort((a, b) {
        final na = double.tryParse(a.number) ?? -1.0;
        final nb = double.tryParse(b.number) ?? -1.0;
        return nb.compareTo(na);
      });
    final currentIdx = sorted.indexWhere((c) => c.id == _currentChapter.id);
    const itemHeight = 56.0;
    final initialOffset =
        currentIdx > 2 ? (currentIdx - 2) * itemHeight : 0.0;
    final sheetScrollCtrl = ScrollController(initialScrollOffset: initialOffset);

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF14181E),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.65,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Chapters (${sorted.length})',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.white70),
                        onPressed: () => Navigator.of(ctx).pop(),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: Colors.white12),
                Expanded(
                  child: ListView.builder(
                    controller: sheetScrollCtrl,
                    itemExtent: itemHeight,
                    itemCount: sorted.length,
                    itemBuilder: (_, index) {
                      final ch = sorted[index];
                      final isCurrent = ch.id == _currentChapter.id;
                      final readAt = _readChapterTimestamps[ch.id];
                      final isRead = readAt != null;
                      final readLabel = (readAt != null && readAt > 0)
                          ? 'Read ${LocalDb.formatReadAt(readAt)}'
                          : null;
                      final subtitleParts = [
                        if (ch.releasedAt != null) ch.releasedAt!,
                        if (readLabel != null) readLabel,
                      ];
                      final label = _chapterLabel(ch);
                      return ListTile(
                        dense: true,
                        selected: isCurrent,
                        selectedTileColor: Theme.of(context)
                            .colorScheme
                            .primary
                            .withValues(alpha: 0.16),
                        title: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: isCurrent
                                ? Theme.of(context).colorScheme.primary
                                : (isRead ? Colors.grey.shade500 : Colors.white),
                            fontWeight: isCurrent
                                ? FontWeight.w700
                                : (isRead ? FontWeight.w400 : FontWeight.w500),
                          ),
                        ),
                        subtitle: subtitleParts.isNotEmpty
                            ? Text(
                                subtitleParts.join(' • '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: isRead && !isCurrent
                                      ? Colors.grey.shade600
                                      : Colors.white54,
                                  fontSize: 12,
                                ),
                              )
                            : null,
                        trailing: isCurrent
                            ? Icon(
                                Icons.play_arrow,
                                size: 18,
                                color: Theme.of(context).colorScheme.primary,
                              )
                            : (isRead
                                ? Icon(
                                    Icons.check,
                                    size: 18,
                                    color: Colors.grey.shade500,
                                  )
                                : null),
                        onTap: () {
                          Navigator.of(ctx).pop();
                          _goToChapter(ch);
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ).whenComplete(sheetScrollCtrl.dispose);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          GestureDetector(
            onTap: () => setState(() => _showOverlay = !_showOverlay),
            child: _buildReaderBody(),
          ),
          if (_showOverlay)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                child: Container(
                  color: Colors.black.withValues(alpha: 0.78),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_back, color: Colors.white),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      Expanded(
                        child: Text(
                          '${widget.mangaTitle} • ${_chapterLabel(_currentChapter)}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.public, color: Colors.white),
                        tooltip: 'Open in WebView',
                        onPressed: _openInWebView,
                      ),
                      IconButton(
                        icon: const Icon(Icons.refresh, color: Colors.white),
                        tooltip: 'Refresh Chapter',
                        onPressed: _loadPages,
                      ),
                      IconButton(
                        icon: Icon(
                          _verticalMode ? Icons.view_day : Icons.menu_book,
                          color: Colors.white,
                        ),
                        tooltip: _verticalMode
                            ? 'Switch to Paged Mode'
                            : 'Switch to Vertical Mode',
                        onPressed: () =>
                            setState(() => _verticalMode = !_verticalMode),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (_showOverlay)
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                child: Container(
                  color: Colors.black.withValues(alpha: 0.78),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton.icon(
                        onPressed: () => _goRelativeChapter(-1),
                        icon: const Icon(Icons.chevron_left),
                        label: const Text('Prev'),
                      ),
                      Expanded(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: widget.allChapters.isEmpty
                              ? null
                              : _showChapterPicker,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 8,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    '${_chapterLabel(_currentChapter)} • ${_pages?.pages.length ?? 0} pages',
                                    textAlign: TextAlign.center,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (widget.allChapters.isNotEmpty) ...[
                                  const SizedBox(width: 4),
                                  const Icon(
                                    Icons.keyboard_arrow_up,
                                    size: 18,
                                    color: Colors.white70,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => _goRelativeChapter(1),
                        icon: const Icon(Icons.chevron_right),
                        label: const Text('Next'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildReaderBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _error!,
                style: const TextStyle(color: Colors.white),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _loadPages,
                child: const Text('Retry'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _openInWebView,
                icon: const Icon(Icons.public),
                label: const Text('Open in WebView'),
              ),
            ],
          ),
        ),
      );
    }

    final pages = _pages?.pages ?? [];
    if (pages.isEmpty) {
      return const Center(
        child: Text(
          'No pages returned by source.',
          style: TextStyle(color: Colors.white70),
        ),
      );
    }

    final headers = ApiClient.instance.imageHeadersFor(widget.sourceId);

    if (_verticalMode) {
      final nextCh = _adjacentChapter(1);
      return NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          final metrics = notification.metrics;
          if (metrics.maxScrollExtent > 0 &&
              metrics.pixels >= metrics.maxScrollExtent * 0.75) {
            _preloadNextChapter();
          }
          final atBottom = metrics.maxScrollExtent > 0 &&
              metrics.pixels >= metrics.maxScrollExtent - 4;
          if (!atBottom) {
            _bottomOverscroll = 0.0;
            _reachedBottomAt = null;
          } else {
            _reachedBottomAt ??= DateTime.now();
          }
          if (notification is ScrollEndNotification) {
            _bottomOverscroll = 0.0;
          } else if (notification is OverscrollNotification &&
              atBottom &&
              notification.dragDetails != null &&
              notification.overscroll > 0 &&
              nextCh != null &&
              !_advancingChapter &&
              !_loading) {
            final settled = _reachedBottomAt != null &&
                DateTime.now().difference(_reachedBottomAt!).inMilliseconds >=
                    400;
            if (settled) {
              _bottomOverscroll += notification.overscroll;
              if (_bottomOverscroll >= 120) {
                _bottomOverscroll = 0.0;
                _goRelativeChapter(1);
              }
            }
          }
          return false;
        },
        child: InteractiveViewer(
          minScale: 1.0,
          maxScale: 3.5,
          child: Scrollbar(
            controller: _scrollCtrl,
            thumbVisibility: true,
            interactive: true,
            thickness: 8,
            radius: const Radius.circular(8),
            child: ListView.builder(
            controller: _scrollCtrl,
            physics: const ClampingScrollPhysics(),
            itemCount: pages.length + 1,
            itemBuilder: (context, index) {
              if (index == pages.length) {
                return Container(
                  padding: const EdgeInsets.fromLTRB(20, 28, 20, 88),
                  color: Colors.black,
                  child: Column(
                    children: [
                      Text(
                        'End of ${_chapterLabel(_currentChapter)}',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (nextCh != null)
                        FilledButton.icon(
                          onPressed: () => _goRelativeChapter(1),
                          icon: const Icon(Icons.arrow_downward),
                          label: Text(
                            'Pull at bottom or tap for ${_chapterLabel(nextCh)}',
                          ),
                        )
                      else
                        const Text(
                          'You are on the latest chapter.',
                          style: TextStyle(color: Colors.white54, fontSize: 12),
                        ),
                    ],
                  ),
                );
              }
              return _ChapterPanelImage(
                url: pages[index],
                headers: headers,
                panelNumber: index + 1,
                fit: BoxFit.fitWidth,
                vertical: true,
              );
            },
          ),
        ),
      ),
      );
    }

    return PageView.builder(
      itemCount: pages.length,
      itemBuilder: (context, index) {
        return InteractiveViewer(
          minScale: 1.0,
          maxScale: 3.5,
          child: Center(
            child: _ChapterPanelImage(
              url: pages[index],
              headers: headers,
              panelNumber: index + 1,
              fit: BoxFit.contain,
              vertical: false,
            ),
          ),
        );
      },
    );
  }
}

class _ChapterPanelImage extends StatefulWidget {
  final String url;
  final Map<String, String> headers;
  final int panelNumber;
  final BoxFit fit;
  final bool vertical;

  const _ChapterPanelImage({
    required this.url,
    required this.headers,
    required this.panelNumber,
    required this.fit,
    required this.vertical,
  });

  @override
  State<_ChapterPanelImage> createState() => _ChapterPanelImageState();
}

class _ChapterPanelImageState extends State<_ChapterPanelImage> {
  int _retryCount = 0;

  Future<void> _retry() async {
    await CachedNetworkImage.evictFromCache(widget.url);
    if (mounted) {
      setState(() => _retryCount++);
    }
  }

  @override
  Widget build(BuildContext context) {
    return CachedNetworkImage(
      key: ValueKey('${widget.url}#$_retryCount'),
      imageUrl: widget.url,
      httpHeaders: widget.headers,
      fit: widget.fit,
      placeholder: (_, __) => SizedBox(
        height: widget.vertical ? 360 : 240,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 8),
              Text(
                'Loading Panel ${widget.panelNumber}...',
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
      errorWidget: (_, __, ___) => Container(
        height: widget.vertical ? 260 : 240,
        width: double.infinity,
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(16),
        color: Colors.grey.shade900,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.broken_image, color: Colors.white54, size: 36),
            const SizedBox(height: 8),
            Text(
              'Panel ${widget.panelNumber} failed to load',
              style: const TextStyle(
                color: Colors.white70,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: _retry,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}
