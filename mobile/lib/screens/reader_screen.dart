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
  String? _error;

  @override
  void initState() {
    super.initState();
    _currentChapter = widget.chapter;
    _loadPages();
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
        });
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

  void _goRelativeChapter(int delta) {
    // Sort ascending by numeric chapter so delta = -1 is Prev and +1 is Next
    final sorted = List<ChapterSummary>.from(widget.allChapters)
      ..sort((a, b) {
        final na = double.tryParse(a.number) ?? 0.0;
        final nb = double.tryParse(b.number) ?? 0.0;
        return na.compareTo(nb);
      });
    final idx = sorted.indexWhere((c) => c.id == _currentChapter.id);
    if (idx == -1) return;
    final targetIdx = idx + delta;
    if (targetIdx < 0 || targetIdx >= sorted.length) return;
    setState(() => _currentChapter = sorted[targetIdx]);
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
      return Scrollbar(
        controller: _scrollCtrl,
        thumbVisibility: true,
        interactive: true,
        thickness: 8,
        radius: const Radius.circular(8),
        child: ListView.builder(
          controller: _scrollCtrl,
          itemCount: pages.length,
          itemBuilder: (context, index) {
            return CachedNetworkImage(
              imageUrl: pages[index],
              httpHeaders: headers,
              fit: BoxFit.fitWidth,
              placeholder: (_, __) => const SizedBox(
                height: 360,
                child: Center(child: CircularProgressIndicator()),
              ),
              errorWidget: (_, __, ___) => const SizedBox(
                height: 200,
                child: Center(
                  child: Icon(Icons.broken_image, color: Colors.white54),
                ),
              ),
            );
          },
        ),
      );
    }

    return PageView.builder(
      itemCount: pages.length,
      itemBuilder: (context, index) {
        return InteractiveViewer(
          child: Center(
            child: CachedNetworkImage(
              imageUrl: pages[index],
              httpHeaders: headers,
              fit: BoxFit.contain,
              placeholder: (_, __) => const CircularProgressIndicator(),
              errorWidget: (_, __, ___) =>
                  const Icon(Icons.broken_image, color: Colors.white54),
            ),
          ),
        );
      },
    );
  }
}
