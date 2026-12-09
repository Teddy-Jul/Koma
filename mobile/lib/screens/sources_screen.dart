import 'package:flutter/material.dart';

import '../models/manga.dart';
import '../services/api_client.dart';
import '../services/local_db.dart';
import 'source_browse_screen.dart';
import 'webview_screen.dart';

class SourcesScreen extends StatefulWidget {
  const SourcesScreen({super.key});

  @override
  State<SourcesScreen> createState() => _SourcesScreenState();
}

class _SourcesScreenState extends State<SourcesScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  final TextEditingController _searchCtrl = TextEditingController();
  List<SourceStatusInfo> _installed = [];
  List<CatalogSourceItem> _catalog = [];
  Set<String> _incognitoIds = {};
  String _catalogLangFilter = 'ALL';
  String _query = '';
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this);
    _load();
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load({bool refreshRepo = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        ApiClient.instance.getSources(),
        ApiClient.instance.getCatalog(refresh: refreshRepo),
        LocalDb.instance.getIncognitoSources(),
      ]);
      if (mounted) {
        setState(() {
          _installed = results[0] as List<SourceStatusInfo>;
          _catalog = results[1] as List<CatalogSourceItem>;
          _incognitoIds = results[2] as Set<String>;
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

  Future<void> _showAddRepoDialog() async {
    final repoCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Extension Repo'),
        content: TextField(
          controller: repoCtrl,
          decoration: const InputDecoration(
            labelText: 'Repo JSON URL',
            hintText: 'https://example.com/extensions.json',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Import'),
          ),
        ],
      ),
    );
    if (confirmed != true || repoCtrl.text.trim().isEmpty) return;
    try {
      await ApiClient.instance.addExtensionRepo(repoCtrl.text.trim());
      await _load(refreshRepo: true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Extension repo imported!')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to import repo: $e')),
        );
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

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();

    final filteredInstalled = _installed.where((src) {
      if (q.isEmpty) return true;
      return src.name.toLowerCase().contains(q) ||
          src.baseUrl.toLowerCase().contains(q);
    }).toList();

    final availableCatalog = _catalog.where((c) {
      if (c.installed) return false;
      if (_catalogLangFilter != 'ALL' &&
          !c.langs.contains(_catalogLangFilter.toLowerCase())) {
        return false;
      }
      if (q.isNotEmpty &&
          !c.name.toLowerCase().contains(q) &&
          !c.description.toLowerCase().contains(q)) {
        return false;
      }
      return true;
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Sources'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh Extension Repo',
            onPressed: () => _load(refreshRepo: true),
          ),
          IconButton(
            icon: const Icon(Icons.playlist_add),
            tooltip: 'Add Extension Repo',
            onPressed: _showAddRepoDialog,
          ),
          IconButton(
            icon: const Icon(Icons.add_link),
            tooltip: 'Add Website by URL',
            onPressed: _showAddUrlDialog,
          ),
        ],
        bottom: TabBar(
          controller: _tabCtrl,
          tabs: [
            Tab(text: 'Installed (${_installed.length})'),
            Tab(text: 'Available (${_catalog.where((c) => !c.installed).length})'),
          ],
        ),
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
                          hintText: 'Search websites...',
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
                      child: TabBarView(
                        controller: _tabCtrl,
                        children: [
                          _buildInstalledTab(filteredInstalled),
                          _buildAvailableTab(availableCatalog),
                        ],
                      ),
                    ),
                  ],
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
                'No installed websites match. Check the Available tab or tap Add URL.',
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: list.length,
        itemBuilder: (context, idx) {
          final src = list[idx];
          final paused = src.pausedReason != null;
          final incognito = _incognitoIds.contains(src.id);
          return Card(
            child: ListTile(
              title: Text(src.name),
              subtitle: Text(
                paused
                    ? 'Paused (Safety): ${src.pausedReason}'
                    : '${incognito ? 'INCOGNITO • ' : ''}${src.langs.join(', ').toUpperCase()} • ${src.baseUrl}',
              ),
              leading: Icon(
                paused
                    ? Icons.warning_amber
                    : (incognito ? Icons.visibility_off : Icons.public),
                color: paused
                    ? Colors.orange
                    : (incognito ? Colors.purpleAccent : Colors.tealAccent),
              ),
              trailing: Row(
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
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SourceBrowseScreen(source: src),
                  ),
                );
                await _load();
              },
              onLongPress: () async {
                final action = await showModalBottomSheet<String>(
                  context: context,
                  builder: (ctx) => SafeArea(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ListTile(
                          leading: Icon(
                            incognito
                                ? Icons.visibility
                                : Icons.visibility_off,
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
                if (action == 'incognito') {
                  await LocalDb.instance.setSourceIncognito(src.id, !incognito);
                  await _load();
                } else if (action == 'remove' && mounted) {
                  final confirmed = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('Remove Source?'),
                      content:
                          Text('Remove ${src.name} from installed sources?'),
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
        },
      ),
    );
  }

  Widget _buildAvailableTab(List<CatalogSourceItem> list) {
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Wrap(
            spacing: 6,
            children: ['ALL', 'EN', 'ID'].map((l) {
              return ChoiceChip(
                label: Text(l, style: const TextStyle(fontSize: 12)),
                visualDensity: VisualDensity.compact,
                selected: _catalogLangFilter == l,
                onSelected: (_) => setState(() => _catalogLangFilter = l),
              );
            }).toList(),
          ),
          const SizedBox(height: 8),
          if (list.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: Text('No available sources match.')),
            )
          else
            ...list.map((cat) => Card(
                  child: ListTile(
                    title: Text(cat.name),
                    subtitle: Text(
                      '${cat.langs.join(', ').toUpperCase()} • ${cat.description}',
                    ),
                    trailing: FilledButton.tonal(
                      onPressed: () async {
                        await ApiClient.instance.installCatalogSource(cat.id);
                        await _load();
                      },
                      child: const Text('Install'),
                    ),
                  ),
                )),
        ],
      ),
    );
  }
}
