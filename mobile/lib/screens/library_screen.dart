import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../models/manga.dart';
import '../services/api_client.dart';
import '../services/local_db.dart';
import '../services/notification_service.dart';
import '../widgets/group_dialogs.dart';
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
  List<String> _groups = [];
  Map<String, String> _groupMap = {};
  Set<String> _collapsedGroups = {};
  String _groupMode = 'none'; // 'none', 'custom', 'source'
  final Set<String> _selectedKeys = {};
  bool _checkingUpdates = false;

  bool get _selecting => _selectedKeys.isNotEmpty;

  String _itemKey(String sourceId, String mangaId) => '$sourceId|$mangaId';

  void _toggleSelect(String key) {
    setState(() {
      if (!_selectedKeys.add(key)) {
        _selectedKeys.remove(key);
      }
    });
  }

  void _selectAllInActiveTab() {
    final keys = _tabCtrl.index == 0
        ? _bookmarks.map((b) => _itemKey(b.sourceId, b.mangaId)).toSet()
        : _history.map((h) => _itemKey(h.sourceId, h.mangaId)).toSet();
    setState(() {
      if (_selectedKeys.length == keys.length && keys.isNotEmpty) {
        _selectedKeys.clear();
      } else {
        _selectedKeys
          ..clear()
          ..addAll(keys);
      }
    });
  }

  Future<void> _deleteSelected() async {
    if (_selectedKeys.isEmpty) return;
    final count = _selectedKeys.length;
    final isBookmarks = _tabCtrl.index == 0;
    final ok = await _confirmDelete(
      isBookmarks ? 'Remove Bookmarks' : 'Remove History',
      'Remove $count selected ${isBookmarks ? 'bookmark(s)' : 'history item(s)'}?',
    );
    if (!ok) return;

    final keys = List<String>.from(_selectedKeys);
    for (final k in keys) {
      final sep = k.indexOf('|');
      if (sep <= 0) continue;
      final sourceId = k.substring(0, sep);
      final mangaId = k.substring(sep + 1);
      if (isBookmarks) {
        await LocalDb.instance.removeBookmark(sourceId, mangaId);
      } else {
        await LocalDb.instance.removeHistory(sourceId, mangaId);
      }
    }
    if (mounted) {
      setState(() => _selectedKeys.clear());
    }
  }

  Future<void> _moveSelectedToGroup() async {
    if (_selectedKeys.isEmpty) return;
    final res = await showPickGroupSheet(
      context,
      namespace: 'library',
      groups: _groups,
    );
    if (!res.picked) return;
    for (final key in _selectedKeys) {
      await LocalDb.instance.setItemGroup('library', key, res.group);
    }
    if (mounted) {
      setState(() {
        _selectedKeys.clear();
        if (_groupMode == 'none' && res.group != null) {
          _groupMode = 'custom';
          LocalDb.instance.setSetting('library_group_mode', 'custom').ignore();
        }
      });
    }
    await _loadData();
  }

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this);
    _tabCtrl.addListener(() {
      if (mounted) {
        setState(() => _selectedKeys.clear());
      }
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
    final results = await Future.wait([
      LocalDb.instance.getBookmarks(),
      LocalDb.instance.getHistory(),
      LocalDb.instance.getGroups('library'),
      LocalDb.instance.getGroupMap('library'),
      LocalDb.instance.getSetting('library_group_mode', 'none'),
      LocalDb.instance.getCollapsedGroups('library'),
    ]);
    if (mounted) {
      setState(() {
        _bookmarks = results[0] as List<BookmarkItem>;
        _history = results[1] as List<HistoryItem>;
        _groups = results[2] as List<String>;
        _groupMap = results[3] as Map<String, String>;
        _groupMode = results[4] as String;
        _collapsedGroups = results[5] as Set<String>;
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
        leading: _selecting
            ? IconButton(
                icon: const Icon(Icons.close),
                tooltip: 'Cancel selection',
                onPressed: () => setState(() => _selectedKeys.clear()),
              )
            : null,
        title: Text(
          _selecting ? '${_selectedKeys.length} selected' : 'Library',
        ),
        actions: _selecting
            ? [
                if (_tabCtrl.index == 0)
                  IconButton(
                    icon: const Icon(Icons.drive_file_move_outlined),
                    tooltip: 'Move to group',
                    onPressed: _moveSelectedToGroup,
                  ),
                IconButton(
                  icon: const Icon(Icons.select_all),
                  tooltip: 'Select all',
                  onPressed: _selectAllInActiveTab,
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                  tooltip: 'Remove selected',
                  onPressed: _deleteSelected,
                ),
              ]
            : [
                PopupMenuButton<String>(
                  icon: Icon(
                    _groupMode == 'none'
                        ? Icons.workspaces_outlined
                        : Icons.workspaces,
                    color: _groupMode == 'none' ? null : Colors.tealAccent,
                  ),
                  tooltip: 'Group items',
                  onSelected: (val) async {
                    if (val == 'manage') {
                      final changed = await showManageGroupsDialog(
                        context,
                        namespace: 'library',
                      );
                      if (changed) await _loadData();
                      return;
                    }
                    setState(() => _groupMode = val);
                    await LocalDb.instance.setSetting('library_group_mode', val);
                  },
                  itemBuilder: (_) => [
                    CheckedPopupMenuItem(
                      value: 'none',
                      checked: _groupMode == 'none',
                      child: const Text('No Grouping'),
                    ),
                    CheckedPopupMenuItem(
                      value: 'custom',
                      checked: _groupMode == 'custom',
                      child: const Text('Group by Custom Folder'),
                    ),
                    CheckedPopupMenuItem(
                      value: 'source',
                      checked: _groupMode == 'source',
                      child: const Text('Group by Source'),
                    ),
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                      value: 'manage',
                      child: Text('Manage Groups...'),
                    ),
                  ],
                ),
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

  Widget _buildBookmarkTile(
    BookmarkItem bm,
    Map<String, HistoryItem> historyByKey,
  ) {
    final key = _itemKey(bm.sourceId, bm.mangaId);
    final hist = historyByKey[key];
    final selected = _selectedKeys.contains(key);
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
                  httpHeaders: ApiClient.instance.imageHeadersFor(bm.sourceId),
                  fit: BoxFit.cover,
                )
              : Container(color: Colors.black26),
        ),
      ),
      title: Text(bm.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        '${bm.sourceName}${chapterInfo != null ? ' • $chapterInfo' : ''}',
      ),
      trailing: _selecting
          ? Checkbox(
              value: selected,
              onChanged: (_) => _toggleSelect(key),
            )
          : const Icon(Icons.chevron_right),
      onLongPress: () => _toggleSelect(key),
      onTap: () async {
        if (_selecting) {
          _toggleSelect(key);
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
        await _loadData();
      },
    );
  }

  Widget _buildBookmarks() {
    if (_bookmarks.isEmpty) {
      return const Center(
        child: Text('No bookmarks yet. Tap the bookmark icon on any manga!'),
      );
    }
    final historyByKey = <String, HistoryItem>{
      for (final h in _history) _itemKey(h.sourceId, h.mangaId): h,
    };
    if (_groupMode == 'none') {
      return RefreshIndicator(
        onRefresh: _checkUpdates,
        child: ListView.builder(
          itemCount: _bookmarks.length,
          itemBuilder: (context, idx) =>
              _buildBookmarkTile(_bookmarks[idx], historyByKey),
        ),
      );
    }

    final grouped = <String, List<BookmarkItem>>{};
    if (_groupMode == 'custom') {
      for (final g in _groups) {
        grouped[g] = [];
      }
      for (final bm in _bookmarks) {
        final key = _itemKey(bm.sourceId, bm.mangaId);
        final g = _groupMap[key];
        final label = (g != null && g.isNotEmpty) ? g : 'Ungrouped';
        grouped.putIfAbsent(label, () => []).add(bm);
      }
    } else {
      for (final bm in _bookmarks) {
        grouped.putIfAbsent(bm.sourceName, () => []).add(bm);
      }
    }
    final entries = grouped.entries
        .where((e) => e.value.isNotEmpty || _groupMode == 'custom')
        .toList();

    return RefreshIndicator(
      onRefresh: _checkUpdates,
      child: ListView.builder(
        itemCount: entries.length,
        itemBuilder: (context, idx) {
          final entry = entries[idx];
          return ExpansionTile(
            key: PageStorageKey('library:$_groupMode:${entry.key}'),
            initiallyExpanded: !_collapsedGroups.contains(entry.key),
            onExpansionChanged: (expanded) {
              if (expanded) {
                _collapsedGroups.remove(entry.key);
              } else {
                _collapsedGroups.add(entry.key);
              }
              LocalDb.instance
                  .setGroupCollapsed('library', entry.key, !expanded)
                  .ignore();
            },
            leading: Icon(
              _groupMode == 'source'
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
                _buildBookmarkTile(bm, historyByKey),
            ],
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
        final key = _itemKey(h.sourceId, h.mangaId);
        final selected = _selectedKeys.contains(key);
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
                      httpHeaders:
                          ApiClient.instance.imageHeadersFor(h.sourceId),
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
          trailing: _selecting
              ? Checkbox(
                  value: selected,
                  onChanged: (_) => _toggleSelect(key),
                )
              : const Icon(Icons.chevron_right),
          onLongPress: () => _toggleSelect(key),
          onTap: () async {
            if (_selecting) {
              _toggleSelect(key);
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
            await _loadData();
          },
        );
      },
    );
  }
}
