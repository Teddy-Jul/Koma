import 'package:flutter/material.dart';

import '../engine/custom_source.dart';
import '../engine/manga_source.dart';
import '../models/manga.dart';
import '../services/api_client.dart';
import '../services/local_db.dart';
import '../widgets/group_dialogs.dart';
import 'source_browse_screen.dart';
import 'webview_screen.dart';

class SourcesScreen extends StatefulWidget {
  const SourcesScreen({super.key});

  @override
  State<SourcesScreen> createState() => _SourcesScreenState();
}

class _SourcesScreenState extends State<SourcesScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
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
      await ApiClient.instance.removeSource(id);
    }
    if (mounted) {
      setState(() => _selectedIds.clear());
    }
    await _load();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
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
        ApiClient.instance.getSources(),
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

  Future<void> _showAddUrlDialog() async {
    final urlCtrl = TextEditingController();
    final nameCtrl = TextEditingController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Website by URL'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: urlCtrl,
              decoration: const InputDecoration(
                labelText: 'Website URL',
                hintText: 'https://example.com',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Display Name (optional)',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Add'),
          ),
        ],
      ),
    );

    if (confirmed != true || urlCtrl.text.trim().isEmpty) return;

    try {
      await ApiClient.instance.addCustomUrl(
        url: urlCtrl.text.trim(),
        name: nameCtrl.text.trim(),
      );
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Website added!')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to add website: $e')),
        );
      }
    }
  }

  Future<void> _showEditSourceDialog(SourceStatusInfo src) async {
    await SourceRegistry.instance.init();
    final registered = SourceRegistry.instance.get(src.id);
    final latestPath = registered is CustomSiteSource
        ? registered.config.selectors['latestPath']
        : null;
    final initialUrl = (latestPath != null && latestPath.isNotEmpty)
        ? '${src.baseUrl}/$latestPath'
        : src.baseUrl;

    final urlCtrl = TextEditingController(text: initialUrl);
    final nameCtrl = TextEditingController(text: src.name);
    final langsCtrl = TextEditingController(text: src.langs.join(', '));
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit Source'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: urlCtrl,
              decoration: const InputDecoration(
                labelText: 'Website URL',
                hintText: 'https://example.com',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Display Name',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: langsCtrl,
              decoration: const InputDecoration(
                labelText: 'Languages (e.g. id, en)',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (confirmed != true || urlCtrl.text.trim().isEmpty) return;

    final parsedLangs = langsCtrl.text
        .split(',')
        .map((s) => s.trim().toLowerCase())
        .where((s) => s.isNotEmpty)
        .toList();

    try {
      await ApiClient.instance.updateCustomUrl(
        existingId: src.id,
        url: urlCtrl.text.trim(),
        name: nameCtrl.text.trim(),
        langs: parsedLangs.isNotEmpty ? parsedLangs : null,
      );
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Source updated!')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to update source: $e')),
        );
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
              await LocalDb.instance.setSetting('sources_group_mode', val);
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
            onPressed: _showAddUrlDialog,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_error!),
                      const SizedBox(height: 10),
                      FilledButton(onPressed: _load, child: const Text('Retry')),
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
                    Expanded(
                      child: _buildInstalledTab(filteredInstalled),
                    ),
                  ],
                ),
    );
  }

  Widget _buildSourceCard(SourceStatusInfo src) {
    final paused = src.pausedReason != null;
    final incognito = _incognitoIds.contains(src.id);
    final selected = _selectedIds.contains(src.id);
    return Card(
      child: ListTile(
        selected: selected,
        title: Text(src.name),
        subtitle: Text(
          paused
              ? 'Paused (Safety): ${src.pausedReason}'
              : '${src.langs.join(', ').toUpperCase()} • ${src.baseUrl}',
        ),
        leading: Icon(
          paused ? Icons.warning_amber : Icons.public,
          color: paused ? Colors.orange : Colors.tealAccent,
        ),
        trailing: _selecting
            ? Checkbox(
                value: selected,
                onChanged: (_) => _toggleSelect(src.id),
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.public),
                    tooltip: 'Open in WebView',
                    onPressed: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => WebViewScreen(
                            url: src.baseUrl,
                            title: src.name,
                          ),
                        ),
                      );
                      ApiClient.instance.clearCacheForSource(src.id);
                      await _load();
                    },
                  ),
                  const Icon(Icons.chevron_right),
                ],
              ),
        onTap: () async {
          if (_selecting) {
            _toggleSelect(src.id);
            return;
          }
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => SourceBrowseScreen(source: src),
            ),
          );
          await _load();
        },
        onLongPress: () async {
          if (_selecting) {
            _toggleSelect(src.id);
            return;
          }
          final action = await showModalBottomSheet<String>(
            context: context,
            builder: (ctx) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    leading: const Icon(Icons.check_box_outlined),
                    title: const Text('Select'),
                    subtitle: const Text('Select multiple sources'),
                    onTap: () => Navigator.of(ctx).pop('select'),
                  ),
                  ListTile(
                    leading: const Icon(Icons.edit_outlined),
                    title: const Text('Edit Source'),
                    subtitle: const Text(
                      'Update URL, display name, or languages',
                    ),
                    onTap: () => Navigator.of(ctx).pop('edit'),
                  ),
                  ListTile(
                    leading: const Icon(Icons.drive_file_move_outlined),
                    title: const Text('Move to Group'),
                    subtitle: Text(
                      _groupMap[src.id]?.isNotEmpty == true
                          ? 'Current: ${_groupMap[src.id]}'
                          : 'Current: Ungrouped',
                    ),
                    onTap: () => Navigator.of(ctx).pop('group'),
                  ),
                  ListTile(
                    leading: Icon(
                      incognito ? Icons.visibility : Icons.visibility_off,
                      color: Colors.purpleAccent,
                    ),
                    title: Text(
                      incognito
                          ? 'Disable Incognito Mode'
                          : 'Enable Incognito Mode',
                    ),
                    subtitle: const Text(
                      'Do not save bookmarks or history for this source',
                    ),
                    onTap: () => Navigator.of(ctx).pop('incognito'),
                  ),
                  ListTile(
                    leading: const Icon(
                      Icons.delete_outline,
                      color: Colors.redAccent,
                    ),
                    title: const Text('Remove Source'),
                    onTap: () => Navigator.of(ctx).pop('remove'),
                  ),
                ],
              ),
            ),
          );
          if (action == 'select') {
            _toggleSelect(src.id);
          } else if (action == 'edit') {
            await _showEditSourceDialog(src);
          } else if (action == 'group' && mounted) {
            final res = await showPickGroupSheet(
              context,
              namespace: 'sources',
              groups: _groups,
              currentGroup: _groupMap[src.id],
            );
            if (res.picked) {
              await LocalDb.instance.setItemGroup(
                'sources',
                src.id,
                res.group,
              );
              if (_groupMode == 'none' && res.group != null) {
                await LocalDb.instance.setSetting(
                  'sources_group_mode',
                  'custom',
                );
              }
              await _load();
            }
          } else if (action == 'incognito') {
            await LocalDb.instance.setSourceIncognito(src.id, !incognito);
            await _load();
          } else if (action == 'remove' && mounted) {
            final confirmed = await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Remove Source?'),
                content: Text('Remove ${src.name} from installed sources?'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(ctx).pop(true),
                    child: const Text('Remove'),
                  ),
                ],
              ),
            );
            if (confirmed == true) {
              await ApiClient.instance.removeSource(src.id);
              await _load();
            }
          }
        },
      ),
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
          itemBuilder: (context, idx) => _buildSourceCard(list[idx]),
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
              for (final src in entry.value) _buildSourceCard(src),
            ],
          );
        },
      ),
    );
  }
}
