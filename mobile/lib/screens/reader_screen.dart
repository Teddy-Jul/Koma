import 'package:flutter/material.dart';

import '../engine/custom_source.dart';
import '../engine/manga_source.dart';
import '../models/manga.dart';
import '../services/api_client.dart';
import '../services/local_db.dart';
import '../services/reader_service.dart';
import 'reader/chapter_panel_image.dart';
import 'reader/reader_overlay.dart';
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
      final data = await ReaderService.instance
          .getChapterPages(
            sourceId: widget.sourceId,
            chapterId: _currentChapter.id,
            mangaId: widget.mangaId,
          )
          .timeout(const Duration(seconds: 35));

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
    ReaderService.instance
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
            ReaderTopBar(
              title: '${widget.mangaTitle} • ${_chapterLabel(_currentChapter)}',
              verticalMode: _verticalMode,
              onBack: () => Navigator.of(context).pop(),
              onOpenWebView: _openInWebView,
              onRefresh: _loadPages,
              onToggleMode: () =>
                  setState(() => _verticalMode = !_verticalMode),
            ),
          if (_showOverlay)
            ReaderBottomBar(
              chapterLabel: _chapterLabel(_currentChapter),
              pageCount: _pages?.pages.length ?? 0,
              hasChapterPicker: widget.allChapters.isNotEmpty,
              onPrev: () => _goRelativeChapter(-1),
              onNext: () => _goRelativeChapter(1),
              onPickChapter: () => showReaderChapterPicker(
                context: context,
                allChapters: widget.allChapters,
                currentChapter: _currentChapter,
                readChapterTimestamps: _readChapterTimestamps,
                chapterLabel: _chapterLabel,
                onSelectChapter: _goToChapter,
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
                            style: TextStyle(
                              color: Colors.white54,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  );
                }
                return ChapterPanelImage(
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
            child: ChapterPanelImage(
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
