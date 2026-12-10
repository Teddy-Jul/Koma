import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../models/manga.dart';
import '../services/api_client.dart';
import '../services/local_db.dart';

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

    try {
      final data = await ApiClient.instance.getChapterPages(
        sourceId: widget.sourceId,
        chapterId: _currentChapter.id,
        mangaId: widget.mangaId,
      );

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

  void _goRelativeChapter(int delta) {
    final target = _adjacentChapter(delta);
    if (target == null) return;
    setState(() {
      _currentChapter = target;
      _advancingChapter = true;
    });
    if (_scrollCtrl.hasClients) _scrollCtrl.jumpTo(0);
    _loadPages();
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
                          '${widget.mangaTitle} • Ch. ${_currentChapter.number}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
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
                        child: Text(
                          'Ch. ${_currentChapter.number} • ${_pages?.pages.length ?? 0} pages',
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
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
          if (notification is OverscrollNotification &&
              notification.overscroll > 28 &&
              metrics.pixels >= metrics.maxScrollExtent - 4 &&
              nextCh != null &&
              !_advancingChapter &&
              !_loading) {
            _goRelativeChapter(1);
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
                        'End of Chapter ${_currentChapter.number}',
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
                            'Scroll down or tap for Chapter ${nextCh.number}',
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
