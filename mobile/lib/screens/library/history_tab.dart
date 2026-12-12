import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../models/manga.dart';
import '../../services/api_client.dart';
import '../../services/local_db.dart';
import '../manga_detail_screen.dart';

class HistoryTab extends StatelessWidget {
  const HistoryTab({
    super.key,
    required this.history,
    required this.selectedKeys,
    required this.selecting,
    required this.itemKey,
    required this.onToggleSelect,
    required this.onReload,
  });

  final List<HistoryItem> history;
  final Set<String> selectedKeys;
  final bool selecting;
  final String Function(String sourceId, String mangaId) itemKey;
  final void Function(String key) onToggleSelect;
  final Future<void> Function() onReload;

  @override
  Widget build(BuildContext context) {
    if (history.isEmpty) {
      return const Center(child: Text('No reading history yet.'));
    }
    return ListView.builder(
      itemCount: history.length,
      itemBuilder: (context, idx) {
        final h = history[idx];
        final key = itemKey(h.sourceId, h.mangaId);
        final selected = selectedKeys.contains(key);
        final when = LocalDb.formatReadAt(h.readAt);
        return ListTile(
          selected: selected,
          isThreeLine: when.isNotEmpty,
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              width: 46,
              height: 64,
              child: h.coverUrl.isNotEmpty
                  ? CachedNetworkImage(
                      imageUrl: h.coverUrl,
                      httpHeaders: ApiClient.instance.imageHeadersFor(
                        h.sourceId,
                      ),
                      fit: BoxFit.cover,
                    )
                  : Container(color: Colors.black26),
            ),
          ),
          title: Text(h.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            when.isNotEmpty
                ? '${h.sourceName} • Ch. ${h.chapterNumber}\n$when'
                : '${h.sourceName} • Last read: Ch. ${h.chapterNumber}',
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
                  sourceId: h.sourceId,
                  mangaId: h.mangaId,
                  initialTitle: h.title,
                  initialCover: h.coverUrl,
                ),
              ),
            );
            await onReload();
          },
        );
      },
    );
  }
}
