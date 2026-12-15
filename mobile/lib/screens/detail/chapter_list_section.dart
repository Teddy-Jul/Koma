import 'package:flutter/material.dart';

import '../../models/manga.dart';
import '../../services/local_db.dart';

class ChapterListSection extends StatelessWidget {
  const ChapterListSection({
    super.key,
    required this.chapters,
    required this.history,
    required this.readChapterTimestamps,
    required this.chaptersNewestFirst,
    required this.sequentialNumbering,
    required this.streamingChapters,
    required this.refreshing,
    required this.onToggleSequential,
    required this.onToggleSort,
    required this.onOpenChapter,
    required this.onLongPressChapter,
  });

  final List<ChapterSummary> chapters;
  final HistoryItem? history;
  final Map<String, int> readChapterTimestamps;
  final bool chaptersNewestFirst;
  final bool sequentialNumbering;
  final bool streamingChapters;
  final bool refreshing;
  final VoidCallback onToggleSequential;
  final VoidCallback onToggleSort;
  final void Function(ChapterSummary ch) onOpenChapter;
  final void Function(ChapterSummary ch, bool isRead) onLongPressChapter;

  @override
  Widget build(BuildContext context) {
    final isSingle = chapters.length == 1 &&
        ((chapters.first.title ?? '').toLowerCase().startsWith('single issue') ||
            (chapters.first.title ?? '').toLowerCase().startsWith('oneshot'));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Text(
                  isSingle
                      ? (chapters.first.title ?? 'Oneshot')
                      : 'Chapters (${chapters.length})',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (streamingChapters || refreshing) ...[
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
                  onPressed: onToggleSequential,
                  icon: const Icon(Icons.format_list_numbered, size: 18),
                  label: Text(sequentialNumbering ? '1..N' : 'Source'),
                ),
                TextButton.icon(
                  onPressed: onToggleSort,
                  icon: const Icon(Icons.swap_vert, size: 18),
                  label: Text(chaptersNewestFirst ? 'Newest' : 'Oldest'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 8),
        ..._buildRows(),
      ],
    );
  }

  List<Widget> _buildRows() {
    final asc = List<ChapterSummary>.from(chapters)
      ..sort((a, b) {
        final na = double.tryParse(a.number) ?? 0.0;
        final nb = double.tryParse(b.number) ?? 0.0;
        return na.compareTo(nb);
      });
    final seqById = <String, int>{
      for (var i = 0; i < asc.length; i++) asc[i].id: i + 1,
    };
    final sorted = chaptersNewestFirst ? asc.reversed.toList() : asc;

    if (sequentialNumbering || sorted.isEmpty) {
      return [for (final ch in sorted) _buildTile(ch, seqById)];
    }

    int? intPart(ChapterSummary ch) {
      final n = double.tryParse(ch.number);
      if (n == null || n <= 0) return null;
      return n.floor();
    }

    final widgets = <Widget>[];
    if (!chaptersNewestFirst) {
      final firstInt = intPart(sorted.first);
      if (firstInt != null && firstInt > 1) {
        widgets.add(_buildMissingRow(firstInt - 1));
      }
    }
    int? prevInt;
    for (final ch in sorted) {
      final curInt = intPart(ch);
      if (prevInt != null && curInt != null) {
        final gap =
            (chaptersNewestFirst ? prevInt - curInt : curInt - prevInt) - 1;
        if (gap > 0) {
          widgets.add(_buildMissingRow(gap));
        }
      }
      widgets.add(_buildTile(ch, seqById));
      if (curInt != null) prevInt = curInt;
    }
    if (chaptersNewestFirst) {
      final lastInt = intPart(sorted.last);
      if (lastInt != null && lastInt > 1) {
        widgets.add(_buildMissingRow(lastInt - 1));
      }
    }
    return widgets;
  }

  Widget _buildMissingRow(int count) {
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

  Widget _buildTile(ChapterSummary ch, Map<String, int> seqById) {
    final lowerChTitle = (ch.title ?? '').trim().toLowerCase();
    final isSingleRow = chapters.length == 1 &&
        (lowerChTitle.startsWith('oneshot') ||
            lowerChTitle.startsWith('single issue'));
    if (isSingleRow) {
      final isRead = readChapterTimestamps.containsKey(ch.id);
      return ListTile(
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 4),
        title: Text(
          ch.title!.trim(),
          style: TextStyle(
            color: isRead ? Colors.grey : null,
            fontWeight: isRead ? FontWeight.normal : FontWeight.w500,
          ),
        ),
        subtitle: (ch.releasedAt != null || ch.lang != null)
            ? Text(
                [if (ch.lang != null) ch.lang!.toUpperCase(), if (ch.releasedAt != null) ch.releasedAt!]
                    .join(' • '),
                style: const TextStyle(fontSize: 12),
              )
            : null,
        trailing: Icon(
          isRead ? Icons.check_circle : Icons.chevron_right,
          size: 18,
          color: isRead ? Colors.tealAccent : null,
        ),
        onTap: () => onOpenChapter(ch),
        onLongPress: () => onLongPressChapter(ch, isRead),
      );
    }

    final seqNum = seqById[ch.id];
    final baseLabel = sequentialNumbering && seqNum != null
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
    final readAt = readChapterTimestamps[ch.id] ??
        (history?.chapterId == ch.id ? history!.readAt : null);
    final isRead = readAt != null;
    final readLabel = (readAt != null && readAt > 0)
        ? 'Read ${LocalDb.formatReadAt(readAt)}'
        : null;
    final origLabel = (sequentialNumbering &&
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
      onTap: () => onOpenChapter(ch),
      onLongPress: () => onLongPressChapter(ch, isRead),
    );
  }
}
