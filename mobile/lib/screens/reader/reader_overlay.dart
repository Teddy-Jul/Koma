import 'package:flutter/material.dart';

import '../../models/manga.dart';
import '../../services/local_db.dart';

class ReaderTopBar extends StatelessWidget {
  const ReaderTopBar({
    super.key,
    required this.title,
    required this.verticalMode,
    required this.onBack,
    required this.onOpenWebView,
    required this.onRefresh,
    required this.onToggleMode,
  });

  final String title;
  final bool verticalMode;
  final VoidCallback onBack;
  final VoidCallback onOpenWebView;
  final VoidCallback onRefresh;
  final VoidCallback onToggleMode;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        child: Container(
          color: Colors.black.withValues(alpha: 0.78),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.arrow_back, color: Colors.white),
                onPressed: onBack,
              ),
              Expanded(
                child: Text(
                  title,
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
                onPressed: onOpenWebView,
              ),
              IconButton(
                icon: const Icon(Icons.refresh, color: Colors.white),
                tooltip: 'Refresh Chapter',
                onPressed: onRefresh,
              ),
              IconButton(
                icon: Icon(
                  verticalMode ? Icons.view_day : Icons.menu_book,
                  color: Colors.white,
                ),
                tooltip: verticalMode
                    ? 'Switch to Paged Mode'
                    : 'Switch to Vertical Mode',
                onPressed: onToggleMode,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ReaderBottomBar extends StatelessWidget {
  const ReaderBottomBar({
    super.key,
    required this.chapterLabel,
    required this.pageCount,
    required this.hasChapterPicker,
    required this.onPrev,
    required this.onNext,
    required this.onPickChapter,
  });

  final String chapterLabel;
  final int pageCount;
  final bool hasChapterPicker;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final VoidCallback onPickChapter;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        child: Container(
          color: Colors.black.withValues(alpha: 0.78),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              TextButton.icon(
                onPressed: onPrev,
                icon: const Icon(Icons.chevron_left),
                label: const Text('Prev'),
              ),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: hasChapterPicker ? onPickChapter : null,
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
                            '${chapterLabel.replaceFirst(RegExp(r'\s*\(\d+\s*pages?\)', caseSensitive: false), '').trim()} • $pageCount pages',
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (hasChapterPicker) ...[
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
                onPressed: onNext,
                icon: const Icon(Icons.chevron_right),
                label: const Text('Next'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

void showReaderChapterPicker({
  required BuildContext context,
  required List<ChapterSummary> allChapters,
  required ChapterSummary currentChapter,
  required Map<String, int> readChapterTimestamps,
  required String Function(ChapterSummary) chapterLabel,
  required void Function(ChapterSummary) onSelectChapter,
}) {
  final sorted = List<ChapterSummary>.from(allChapters)
    ..sort((a, b) {
      final na = double.tryParse(a.number) ?? -1.0;
      final nb = double.tryParse(b.number) ?? -1.0;
      return nb.compareTo(na);
    });
  final currentIdx = sorted.indexWhere((c) => c.id == currentChapter.id);
  const itemHeight = 56.0;
  final initialOffset = currentIdx > 2 ? (currentIdx - 2) * itemHeight : 0.0;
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
                    final isCurrent = ch.id == currentChapter.id;
                    final readAt = readChapterTimestamps[ch.id];
                    final isRead = readAt != null;
                    final readLabel = (readAt != null && readAt > 0)
                        ? 'Read ${LocalDb.formatReadAt(readAt)}'
                        : null;
                    final subtitleParts = [
                      if (ch.releasedAt != null) ch.releasedAt!,
                      if (readLabel != null) readLabel,
                    ];
                    return ListTile(
                      dense: true,
                      selected: isCurrent,
                      selectedTileColor: Theme.of(context)
                          .colorScheme
                          .primary
                          .withValues(alpha: 0.16),
                      title: Text(
                        chapterLabel(ch),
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
                        onSelectChapter(ch);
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
