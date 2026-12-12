import 'package:flutter/material.dart';

import '../models/manga.dart';
import '../services/local_db.dart';
import '../services/notification_service.dart';
import '../widgets/group_dialogs.dart';
import 'library/bookmarks_tab.dart';
import 'library/history_tab.dart';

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
    final count = await NotificationService.instance.checkBookmarkUpdates(
      langs: langs,
    );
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
                  icon: const Icon(
                    Icons.delete_outline,
                    color: Colors.redAccent,
                  ),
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
                    await LocalDb.instance.setSetting(
                      'library_group_mode',
                      val,
                    );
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
          BookmarksTab(
            bookmarks: _bookmarks,
            history: _history,
            groups: _groups,
            groupMap: _groupMap,
            collapsedGroups: _collapsedGroups,
            groupMode: _groupMode,
            selectedKeys: _selectedKeys,
            selecting: _selecting,
            itemKey: _itemKey,
            onToggleSelect: _toggleSelect,
            onCheckUpdates: _checkUpdates,
            onReload: _loadData,
          ),
          HistoryTab(
            history: _history,
            selectedKeys: _selectedKeys,
            selecting: _selecting,
            itemKey: _itemKey,
            onToggleSelect: _toggleSelect,
            onReload: _loadData,
          ),
        ],
      ),
    );
  }
}
