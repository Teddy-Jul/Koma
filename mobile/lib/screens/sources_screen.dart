import 'package:flutter/material.dart';

import '../engine/custom_source.dart';
import '../engine/manga_source.dart';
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

class _SourcesScreenState extends State<SourcesScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  List<SourceStatusInfo> _installed = [];
  Set<String> _incognitoIds = {};
  String _query = '';
  bool _loading = true;
  String? _error;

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
      ]);
      if (mounted) {
        setState(() {
          _installed = results[0] as List<SourceStatusInfo>;
          _incognitoIds = results[1] as Set<String>;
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
        title: Text('Sources (${_installed.length})'),
        actions: [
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
                    : '${src.langs.join(', ').toUpperCase()} • ${src.baseUrl}',
              ),
              leading: Icon(
                paused ? Icons.warning_amber : Icons.public,
                color: paused ? Colors.orange : Colors.tealAccent,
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
                          leading: const Icon(Icons.edit_outlined),
                          title: const Text('Edit Source'),
                          subtitle: const Text(
                            'Update URL, display name, or languages',
                          ),
                          onTap: () => Navigator.of(ctx).pop('edit'),
                        ),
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
                if (action == 'edit') {
                  await _showEditSourceDialog(src);
                } else if (action == 'incognito') {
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
}
