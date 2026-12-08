import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../models/manga.dart';
import '../services/api_client.dart';
import '../services/local_db.dart';
import '../services/notification_service.dart';
import 'manga_detail_screen.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  List<BookmarkItem> _bookmarks = [];
  List<HistoryItem> _history = [];
  bool _checkingUpdates = false;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this);
    _tabCtrl.addListener(() {
      if (mounted) setState(() {});
    });
    _loadData();
    LocalDb.instance.libraryRevision.addListener(_loadData);
  }

  Future<bool> _confirmDelete(String title, String message) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    return result == true;
  }

  @override
  void dispose() {
    LocalDb.instance.libraryRevision.removeListener(_loadData);
    _tabCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    final bms = await LocalDb.instance.getBookmarks();
    final hist = await LocalDb.instance.getHistory();
    if (mounted) {
      setState(() {
        _bookmarks = bms;
        _history = hist;
      });
    }
  }

  Future<void> _checkUpdates() async {
    setState(() => _checkingUpdates = true);
    final savedLangs = await LocalDb.instance.getSetting('langs', 'id,en');
    final langs = savedLangs
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final count =
        await NotificationService.instance.checkBookmarkUpdates(langs: langs);
    await _loadData();
    if (mounted) {
      setState(() => _checkingUpdates = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            count > 0
                ? 'Found $count updated manga! Notifications sent.'
                : 'All bookmarked manga are up to date.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Library'),
        actions: [
          if (_tabCtrl.index == 1 && _history.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep_outlined),
              tooltip: 'Clear history',
              onPressed: () async {
                final ok = await _confirmDelete(
                  'Clear Reading History',
                  'Remove all reading history entries?',
                );
                if (ok) {
                  await LocalDb.instance.clearHistory();
                }
              },
            ),
          if (_checkingUpdates)
            const Padding(
              padding: EdgeInsets.all(14),
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            IconButton(
              icon: const Icon(Icons.notifications_active_outlined),
              tooltip: 'Check bookmark updates',
              onPressed: _checkUpdates,
            ),
        ],
        bottom: TabBar(
          controller: _tabCtrl,
          tabs: [
            Tab(text: 'Bookmarks (${_bookmarks.length})'),
            Tab(text: 'History (${_history.length})'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabCtrl,
        children: [
          _buildBookmarks(),
          _buildHistory(),
        ],
      ),
    );
  }

  Widget _buildBookmarks() {
    if (_bookmarks.isEmpty) {
      return const Center(
        child: Text('No bookmarks yet. Tap the bookmark icon on any manga!'),
      );
    }
    return RefreshIndicator(
      onRefresh: _checkUpdates,
      child: ListView.builder(
        itemCount: _bookmarks.length,
        itemBuilder: (context, idx) {
          final bm = _bookmarks[idx];
          return ListTile(
            leading: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                width: 46,
                height: 64,
                child: bm.coverUrl.isNotEmpty
                    ? CachedNetworkImage(
                        imageUrl: bm.coverUrl,
                        httpHeaders:
                            ApiClient.instance.imageHeadersFor(bm.sourceId),
                        fit: BoxFit.cover,
                      )
                    : Container(color: Colors.black26),
              ),
            ),
            title: Text(bm.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              '${bm.sourceName}${bm.lastKnownChapter != null ? ' • ${bm.lastKnownChapter}' : ''}',
            ),
            trailing: const Icon(Icons.chevron_right),
            onLongPress: () async {
              final ok = await _confirmDelete(
                'Remove Bookmark',
                'Remove "${bm.title}" from bookmarks?',
              );
              if (ok) {
                await LocalDb.instance.removeBookmark(bm.sourceId, bm.mangaId);
              }
            },
            onTap: () async {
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
              await _loadData();
            },
          );
        },
      ),
    );
  }

  Widget _buildHistory() {
    if (_history.isEmpty) {
      return const Center(child: Text('No reading history yet.'));
    }
    return ListView.builder(
      itemCount: _history.length,
      itemBuilder: (context, idx) {
        final h = _history[idx];
        return ListTile(
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              width: 46,
              height: 64,
              child: h.coverUrl.isNotEmpty
                  ? CachedNetworkImage(
                      imageUrl: h.coverUrl,
                      httpHeaders:
                          ApiClient.instance.imageHeadersFor(h.sourceId),
                      fit: BoxFit.cover,
                    )
                  : Container(color: Colors.black26),
            ),
          ),
          title: Text(h.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text('${h.sourceName} • Last read: Ch. ${h.chapterNumber}'),
          trailing: const Icon(Icons.chevron_right),
          onLongPress: () async {
            final ok = await _confirmDelete(
              'Remove History',
              'Remove "${h.title}" from reading history?',
            );
            if (ok) {
              await LocalDb.instance.removeHistory(h.sourceId, h.mangaId);
            }
          },
          onTap: () async {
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
            await _loadData();
          },
        );
      },
    );
  }
}
