import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../models/manga.dart';
import '../../services/api_client.dart';
import '../../services/local_db.dart';
import '../manga_detail_screen.dart';

class BookmarksTab extends StatelessWidget {
  const BookmarksTab({
    super.key,
    required this.bookmarks,
    required this.history,
    required this.groups,
    required this.groupMap,
    required this.collapsedGroups,
    required this.groupMode,
    required this.selectedKeys,
    required this.selecting,
    required this.itemKey,
    required this.onToggleSelect,
    required this.onCheckUpdates,
    required this.onReload,
  });

  final List<BookmarkItem> bookmarks;
  final List<HistoryItem> history;
  final List<String> groups;
  final Map<String, String> groupMap;
  final Set<String> collapsedGroups;
  final String groupMode;
  final Set<String> selectedKeys;
  final bool selecting;
  final String Function(String sourceId, String mangaId) itemKey;
  final void Function(String key) onToggleSelect;
  final Future<void> Function() onCheckUpdates;
  final Future<void> Function() onReload;

  @override
  Widget build(BuildContext context) {
    if (bookmarks.isEmpty) {
      return const Center(
        child: Text('No bookmarks yet. Tap the bookmark icon on any manga!'),
      );
    }
    final historyByKey = <String, HistoryItem>{
      for (final h in history) itemKey(h.sourceId, h.mangaId): h,
    };
    if (groupMode == 'none') {
      return RefreshIndicator(
        onRefresh: onCheckUpdates,
        child: ListView.builder(
          itemCount: bookmarks.length,
          itemBuilder: (context, idx) =>
              _buildTile(context, bookmarks[idx], historyByKey),
        ),
      );
    }

    final grouped = <String, List<BookmarkItem>>{};
    if (groupMode == 'custom') {
      for (final g in groups) {
        grouped[g] = [];
      }
      for (final bm in bookmarks) {
        final key = itemKey(bm.sourceId, bm.mangaId);
        final g = groupMap[key];
        final label = (g != null && g.isNotEmpty) ? g : 'Ungrouped';
        grouped.putIfAbsent(label, () => []).add(bm);
      }
    } else {
      for (final bm in bookmarks) {
        grouped.putIfAbsent(bm.sourceName, () => []).add(bm);
      }
    }
    final entries = grouped.entries
        .where((e) => e.value.isNotEmpty || groupMode == 'custom')
        .toList();

    return RefreshIndicator(
      onRefresh: onCheckUpdates,
      child: ListView.builder(
        itemCount: entries.length,
        itemBuilder: (context, idx) {
          final entry = entries[idx];
          return ExpansionTile(
            key: PageStorageKey('library:$groupMode:${entry.key}'),
            initiallyExpanded: !collapsedGroups.contains(entry.key),
            onExpansionChanged: (expanded) {
              if (expanded) {
                collapsedGroups.remove(entry.key);
              } else {
                collapsedGroups.add(entry.key);
              }
              LocalDb.instance
                  .setGroupCollapsed('library', entry.key, !expanded)
                  .ignore();
            },
            leading: Icon(
              groupMode == 'source'
                  ? Icons.public
                  : (entry.key == 'Ungrouped'
                      ? Icons.folder_off_outlined
                      : Icons.folder_outlined),
              size: 20,
              color: Colors.tealAccent,
            ),
            title: Text(
              '${entry.key} (${entry.value.length})',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            children: [
              for (final bm in entry.value)
                _buildTile(context, bm, historyByKey),
            ],
          );
        },
      ),
    );
  }

  Widget _buildTile(
    BuildContext context,
    BookmarkItem bm,
    Map<String, HistoryItem> historyByKey,
  ) {
    final key = itemKey(bm.sourceId, bm.mangaId);
    final hist = historyByKey[key];
    final selected = selectedKeys.contains(key);
    final chapterInfo = hist != null
        ? (bm.lastKnownChapter != null &&
                bm.lastKnownChapter != 'Ch. ${hist.chapterNumber}'
            ? 'Read Ch. ${hist.chapterNumber} (Latest: ${bm.lastKnownChapter})'
            : 'Read Ch. ${hist.chapterNumber}')
        : bm.lastKnownChapter;

    return ListTile(
      selected: selected,
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          width: 46,
          height: 64,
          child: bm.coverUrl.isNotEmpty
              ? CachedNetworkImage(
                  imageUrl: bm.coverUrl,
                  httpHeaders: ApiClient.instance.imageHeadersFor(
                    bm.sourceId,
                  ),
                  fit: BoxFit.cover,
                )
              : Container(color: Colors.black26),
        ),
      ),
      title: Text(bm.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        '${bm.sourceName}${chapterInfo != null ? ' • $chapterInfo' : ''}',
      ),
      trailing: selecting
          ? Checkbox(
              value: selected,
              onChanged: (_) => onToggleSelect(key),
            )
          : const Icon(Icons.chevron_right),
      onLongPress: () => onToggleSelect(key),
      onTap: () async {
        if (selecting) {
          onToggleSelect(key);
          return;
        }
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => MangaDetailScreen(
              sourceId: bm.sourceId,
              mangaId: bm.mangaId,
              initialTitle: bm.title,
              initialCover: bm.coverUrl,
            ),
          ),
        );
        await onReload();
      },
    );
  }
}
