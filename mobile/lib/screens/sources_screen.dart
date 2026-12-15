import 'package:flutter/material.dart';

import '../models/manga.dart';
import '../services/local_db.dart';
import '../services/source_catalog_service.dart';
import '../widgets/group_dialogs.dart';
import 'sources/extension_repo_sheet.dart';
import 'sources/source_card.dart';
import 'sources/source_dialogs.dart';

class SourcesScreen extends StatefulWidget {
  const SourcesScreen({super.key});

  @override
  State<SourcesScreen> createState() => _SourcesScreenState();
}

class _SourcesScreenState extends State<SourcesScreen>
    with SingleTickerProviderStateMixin {
  final TextEditingController _searchCtrl = TextEditingController();
  final GlobalKey<ExtensionsTabState> _extKey = GlobalKey<ExtensionsTabState>();
  late final TabController _tabCtrl;
  List<SourceStatusInfo> _installed = [];
  Set<String> _incognitoIds = {};
  List<String> _groups = [];
  Map<String, String> _groupMap = {};
  Set<String> _collapsedGroups = {};
  String _groupMode = 'none'; // 'none', 'custom', 'lang'
  final Set<String> _selectedIds = {};
  String _query = '';
  bool _loading = true;
  String? _error;

  bool get _selecting => _selectedIds.isNotEmpty;

  void _toggleSelect(String id) {
    setState(() {
      if (!_selectedIds.add(id)) {
        _selectedIds.remove(id);
      }
    });
  }

  void _selectAll(List<SourceStatusInfo> list) {
    final ids = list.map((s) => s.id).toSet();
    setState(() {
      if (_selectedIds.length == ids.length && ids.isNotEmpty) {
        _selectedIds.clear();
      } else {
        _selectedIds
          ..clear()
          ..addAll(ids);
      }
    });
  }

  Future<void> _moveSelectedToGroup() async {
    if (_selectedIds.isEmpty) return;
    final res = await showPickGroupSheet(
      context,
      namespace: 'sources',
      groups: _groups,
    );
    if (!res.picked) return;
    for (final id in _selectedIds) {
      await LocalDb.instance.setItemGroup('sources', id, res.group);
    }
    if (mounted) {
      setState(() {
        _selectedIds.clear();
        if (_groupMode == 'none' && res.group != null) {
          _groupMode = 'custom';
          LocalDb.instance.setSetting('sources_group_mode', 'custom').ignore();
        }
      });
    }
    await _load();
  }

  Future<void> _removeSelected() async {
    if (_selectedIds.isEmpty) return;
    final count = _selectedIds.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Sources?'),
        content: Text('Remove $count selected source(s)?'),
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
    if (confirmed != true) return;
    for (final id in List<String>.from(_selectedIds)) {
      await SourceCatalogService.instance.removeSource(id);
    }
    if (mounted) {
      setState(() => _selectedIds.clear());
    }
    await _load();
  }

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this);
    _tabCtrl.addListener(() {
      if (mounted) setState(() {});
    });
    SourceCatalogService.instance.sourcesRevision.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    SourceCatalogService.instance.sourcesRevision.removeListener(_load);
    _tabCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        SourceCatalogService.instance.getSources(),
        LocalDb.instance.getIncognitoSources(),
        LocalDb.instance.getGroups('sources'),
        LocalDb.instance.getGroupMap('sources'),
        LocalDb.instance.getSetting('sources_group_mode', 'none'),
        LocalDb.instance.getCollapsedGroups('sources'),
      ]);
      if (mounted) {
        setState(() {
          _installed = results[0] as List<SourceStatusInfo>;
          _incognitoIds = results[1] as Set<String>;
          _groups = results[2] as List<String>;
          _groupMap = results[3] as Map<String, String>;
          _groupMode = results[4] as String;
          _collapsedGroups = results[5] as Set<String>;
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

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final filteredInstalled = _installed.where((src) {
      if (q.isEmpty) return true;
      return src.name.toLowerCase().contains(q) ||
          src.baseUrl.toLowerCase().contains(q);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        leading: _selecting
            ? IconButton(
                icon: const Icon(Icons.close),
                tooltip: 'Cancel selection',
                onPressed: () => setState(() => _selectedIds.clear()),
              )
            : null,
        title: Text(
          _selecting
              ? '${_selectedIds.length} selected'
              : 'Sources (${_installed.length})',
        ),
        bottom: TabBar(
          controller: _tabCtrl,
          tabs: [
            Tab(text: 'Installed (${_installed.length})'),
            const Tab(text: 'Extensions'),
          ],
        ),
        actions: _selecting
            ? [
                IconButton(
                  icon: const Icon(Icons.drive_file_move_outlined),
                  tooltip: 'Move to group',
                  onPressed: _moveSelectedToGroup,
                ),
                IconButton(
                  icon: const Icon(Icons.select_all),
                  tooltip: 'Select all',
                  onPressed: () => _selectAll(filteredInstalled),
                ),
                IconButton(
                  icon: const Icon(
                    Icons.delete_outline,
                    color: Colors.redAccent,
                  ),
                  tooltip: 'Remove selected',
                  onPressed: _removeSelected,
                ),
              ]
            : (_tabCtrl.index == 1
                ? [
                    IconButton(
                      icon: Icon(
                        Icons.translate,
                        color: (_extKey.currentState?.hasLanguageFilter ?? false)
                            ? Colors.tealAccent
                            : null,
                      ),
                      tooltip: 'Filter Languages',
                      onPressed: () => _extKey.currentState?.openLanguageFilter(),
                    ),
                    IconButton(
                      icon: const Icon(Icons.dns_outlined),
                      tooltip: 'Extension Repositories',
                      onPressed: () => _extKey.currentState?.openReposScreen(),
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
                  tooltip: 'Group sources',
                  onSelected: (val) async {
                    if (val == 'manage') {
                      final changed = await showManageGroupsDialog(
                        context,
                        namespace: 'sources',
                      );
                      if (changed) await _load();
                      return;
                    }
                    setState(() => _groupMode = val);
                    await LocalDb.instance.setSetting(
                      'sources_group_mode',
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
                      value: 'lang',
                      checked: _groupMode == 'lang',
                      child: const Text('Group by Language'),
                    ),
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                      value: 'manage',
                      child: Text('Manage Groups...'),
                    ),
                  ],
                ),
                IconButton(
                  icon: const Icon(Icons.add_link),
                  tooltip: 'Add Website by URL',
                  onPressed: () async {
                    final added = await showAddSourceUrlDialog(context);
                    if (added) await _load();
                  },
                ),
                  ]),
      ),
      body: TabBarView(
        controller: _tabCtrl,
        children: [
          _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_error!),
                          const SizedBox(height: 10),
                          FilledButton(
                            onPressed: _load,
                            child: const Text('Retry'),
                          ),
                        ],
                      ),
                    )
                  : Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                          child: TextField(
                        controller: _searchCtrl,
                        onChanged: (v) => setState(() => _query = v),
                        decoration: InputDecoration(
                          hintText: 'Search installed websites...',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: _query.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear),
                                  onPressed: () {
                                    _searchCtrl.clear();
                                    setState(() => _query = '');
                                  },
                                )
                              : null,
                          filled: true,
                          isDense: true,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                      Expanded(child: _buildInstalledTab(filteredInstalled)),
                    ],
                  ),
          ExtensionsTab(
            key: _extKey,
            onFilterChanged: () {
              if (mounted) setState(() {});
            },
          ),
        ],
      ),
    );
  }

  Widget _buildCard(SourceStatusInfo src) {
    return SourceCard(
      source: src,
      incognito: _incognitoIds.contains(src.id),
      selecting: _selecting,
      selected: _selectedIds.contains(src.id),
      groups: _groups,
      currentGroup: _groupMap[src.id],
      groupMode: _groupMode,
      onToggleSelect: () => _toggleSelect(src.id),
      onReload: _load,
    );
  }

  Widget _buildInstalledTab(List<SourceStatusInfo> list) {
    if (list.isEmpty) {
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: const [
            Center(
              child: Text(
                'No installed websites match. Tap the Add URL button above to add one.',
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      );
    }

    if (_groupMode == 'none') {
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: list.length,
          itemBuilder: (context, idx) => _buildCard(list[idx]),
        ),
      );
    }

    final grouped = <String, List<SourceStatusInfo>>{};
    if (_groupMode == 'custom') {
      for (final g in _groups) {
        grouped[g] = [];
      }
      for (final src in list) {
        final g = _groupMap[src.id];
        final label = (g != null && g.isNotEmpty) ? g : 'Ungrouped';
        grouped.putIfAbsent(label, () => []).add(src);
      }
    } else {
      for (final src in list) {
        final label = src.langs.length > 1
            ? 'Multi-language (${src.langs.map((e) => e.toUpperCase()).join(', ')})'
            : (src.langs.isNotEmpty ? src.langs.first.toUpperCase() : 'Other');
        grouped.putIfAbsent(label, () => []).add(src);
      }
    }
    final entries = grouped.entries
        .where((e) => e.value.isNotEmpty || _groupMode == 'custom')
        .toList();

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: entries.length,
        itemBuilder: (context, idx) {
          final entry = entries[idx];
          return ExpansionTile(
            key: PageStorageKey('sources:$_groupMode:${entry.key}'),
            initiallyExpanded: !_collapsedGroups.contains(entry.key),
            onExpansionChanged: (expanded) {
              if (expanded) {
                _collapsedGroups.remove(entry.key);
              } else {
                _collapsedGroups.add(entry.key);
              }
              LocalDb.instance
                  .setGroupCollapsed('sources', entry.key, !expanded)
                  .ignore();
            },
            leading: Icon(
              _groupMode == 'lang'
                  ? Icons.translate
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
              for (final src in entry.value) _buildCard(src),
            ],
          );
        },
      ),
    );
  }
}
