import 'package:flutter/material.dart';

import '../../engine/custom_source.dart';
import '../../engine/manga_source.dart';
import '../../engine/source_extension.dart';
import '../../services/source_catalog_service.dart';

Future<void> showExtensionRepoSheet(BuildContext context) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => const _ExtensionRepoSheet(),
  );
}

class _ExtensionRepoSheet extends StatefulWidget {
  const _ExtensionRepoSheet();

  @override
  State<_ExtensionRepoSheet> createState() => _ExtensionRepoSheetState();
}

class _ExtensionRepoSheetState extends State<_ExtensionRepoSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  List<String> _repos = [];
  List<SourceExtensionConfig> _extensions = [];
  Map<String, String?> _installedVersions = {};
  Set<String> _installedHosts = {};
  final Set<String> _busyIds = {};
  String _query = '';
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadReposAndExtensions();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshInstalledState() async {
    await SourceRegistry.instance.init();
    final infos = await SourceCatalogService.instance.getSources();
    final versions = <String, String?>{};
    final hosts = <String>{};
    for (final info in infos) {
      final reg = SourceRegistry.instance.get(info.id);
      versions[info.id] = reg is CustomSiteSource ? reg.config.version : null;
      final host = (Uri.tryParse(info.baseUrl)?.host ?? '')
          .replaceFirst(RegExp(r'^www\.'), '')
          .toLowerCase();
      if (host.isNotEmpty) hosts.add(host);
    }
    if (!mounted) return;
    setState(() {
      _installedVersions = versions;
      _installedHosts = hosts;
    });
  }

  Future<void> _loadReposAndExtensions() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final repos = await SourceCatalogService.instance.getExtensionRepos();
      await _refreshInstalledState();
      final fetched = <SourceExtensionConfig>[];
      final seen = <String>{};
      String? firstErr;
      for (final repo in repos) {
        try {
          final items =
              await SourceCatalogService.instance.fetchExtensionIndex(repo);
          for (final item in items) {
            if (seen.add(item.id)) fetched.add(item);
          }
        } catch (e) {
          firstErr ??= e.toString();
        }
      }
      if (!mounted) return;
      setState(() {
        _repos = repos;
        _extensions = fetched;
        _error = (fetched.isEmpty && firstErr != null) ? firstErr : null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _addRepoDialog() async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Extension Repository'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            labelText: 'Repository, index.pb, or index.json URL',
            hintText: 'https://example.com/index.pb',
          ),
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
    if (ok != true || ctrl.text.trim().isEmpty) return;
    try {
      await SourceCatalogService.instance.addExtensionRepo(ctrl.text.trim());
      await _loadReposAndExtensions();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Invalid repository URL: $e')),
        );
      }
    }
  }

  Future<void> _importJsonDialog() async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Import Extension JSON'),
        content: TextField(
          controller: ctrl,
          maxLines: 6,
          decoration: const InputDecoration(
            labelText: 'Paste Koma extension JSON or index.min.json',
            border: OutlineInputBorder(),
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
    if (ok != true || ctrl.text.trim().isEmpty) return;
    try {
      final count = await SourceCatalogService.instance
          .importExtensionJson(ctrl.text.trim());
      await _refreshInstalledState();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Imported $count extension(s) into Koma')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Import failed: $e')),
        );
      }
    }
  }

  Future<void> _toggleInstall(SourceExtensionConfig ext) async {
    setState(() => _busyIds.add(ext.id));
    try {
      final installedVer = _installedVersions[ext.id];
      if (installedVer != null && installedVer == ext.version) {
        await SourceCatalogService.instance.removeSource(ext.id);
      } else {
        await SourceCatalogService.instance.installExtension(ext);
      }
      await _refreshInstalledState();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Action failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busyIds.remove(ext.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? _extensions
        : _extensions.where((e) {
            return e.name.toLowerCase().contains(q) ||
                e.baseUrl.toLowerCase().contains(q) ||
                e.langs.any((l) => l.toLowerCase().contains(q));
          }).toList();

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (_, scrollCtrl) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
            child: Row(
              children: [
                const Icon(Icons.extension_outlined, color: Colors.tealAccent),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'In-App Extensions',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton.icon(
                  onPressed: _importJsonDialog,
                  icon: const Icon(Icons.code, size: 18),
                  label: const Text('JSON'),
                ),
                FilledButton.icon(
                  onPressed: _addRepoDialog,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Repo'),
                ),
              ],
            ),
          ),
          if (_repos.isNotEmpty)
            SizedBox(
              height: 36,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: _repos.length,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (_, idx) {
                  final repo = _repos[idx];
                  final host = Uri.tryParse(repo)?.host ?? repo;
                  return InputChip(
                    label: Text(host, style: const TextStyle(fontSize: 12)),
                    onDeleted: () async {
                      await SourceCatalogService.instance
                          .removeExtensionRepo(repo);
                      await _loadReposAndExtensions();
                    },
                  );
                },
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              controller: _searchCtrl,
              decoration: const InputDecoration(
                hintText: 'Search extensions by name or language...',
                prefixIcon: Icon(Icons.search),
                isDense: true,
                border: OutlineInputBorder(),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_error!, textAlign: TextAlign.center),
                              const SizedBox(height: 10),
                              FilledButton(
                                onPressed: _loadReposAndExtensions,
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : filtered.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                _repos.isEmpty
                                    ? 'Tap + Repo to add an extension repository URL (index.min.json / index.json) or JSON to paste an extension pack. Sources install directly inside Koma with no extra APKs.'
                                    : 'No matching extensions found.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white70),
                              ),
                            ),
                          )
                        : ListView.builder(
                            controller: scrollCtrl,
                            itemCount: filtered.length,
                            itemBuilder: (_, idx) {
                              final ext = filtered[idx];
                              final installedVer = _installedVersions[ext.id];
                              final host = (Uri.tryParse(ext.baseUrl)?.host ?? '')
                                  .replaceFirst(RegExp(r'^www\.'), '')
                                  .toLowerCase();
                              final isInstalled = installedVer != null ||
                                  _installedHosts.contains(host);
                              final hasUpdate = installedVer != null &&
                                  installedVer != ext.version;
                              final busy = _busyIds.contains(ext.id);

                              return ListTile(
                                title: Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        ext.name,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      ext.langs.join(',').toUpperCase(),
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: Colors.tealAccent,
                                      ),
                                    ),
                                    if (ext.nsfw) ...[
                                      const SizedBox(width: 6),
                                      const Text(
                                        '18+',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: Colors.orangeAccent,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                subtitle: Text(
                                  'v${ext.version} • $host',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: busy
                                    ? const SizedBox(
                                        width: 22,
                                        height: 22,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : OutlinedButton(
                                        onPressed: () => _toggleInstall(ext),
                                        child: Text(
                                          hasUpdate
                                              ? 'Update'
                                              : (isInstalled
                                                  ? 'Uninstall'
                                                  : 'Install'),
                                        ),
                                      ),
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }
}
