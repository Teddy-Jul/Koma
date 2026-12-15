import 'package:flutter/material.dart';

import '../../engine/custom_source.dart';
import '../../engine/manga_source.dart';
import '../../engine/source_extension.dart';
import '../../services/local_db.dart';
import '../../services/source_catalog_service.dart';

Future<void> showExtensionRepoSheet(BuildContext context) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => const SizedBox(height: 600, child: ExtensionsTab()),
  );
}

class ExtensionsTab extends StatefulWidget {
  const ExtensionsTab({super.key});

  @override
  State<ExtensionsTab> createState() => _ExtensionsTabState();
}

class _ExtensionsTabState extends State<ExtensionsTab>
    with AutomaticKeepAliveClientMixin {
  final TextEditingController _searchCtrl = TextEditingController();
  List<String> _repos = [];
  List<SourceExtensionConfig> _extensions = [];
  Map<String, String?> _installedVersions = {};
  Set<String> _installedHosts = {};
  final Set<String> _busyIds = {};
  String _query = '';
  String _selectedLang = 'all';
  bool _hideNsfw = false;
  bool _loading = false;
  String? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _loadReposAndExtensions();
    SourceCatalogService.instance.sourcesRevision.addListener(
      _refreshInstalledState,
    );
  }

  @override
  void dispose() {
    SourceCatalogService.instance.sourcesRevision.removeListener(
      _refreshInstalledState,
    );
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshInstalledState() async {
    await SourceRegistry.instance.init();
    final infos = await SourceCatalogService.instance.getSources();
    final hideNsfw =
        await LocalDb.instance.getSetting('hide_nsfw', 'false') == 'true';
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
      _hideNsfw = hideNsfw;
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

  List<String> _availableLanguages() {
    final counts = <String, int>{};
    for (final ext in _extensions) {
      if (_hideNsfw && ext.nsfw) continue;
      for (final raw in ext.langs) {
        final code = raw.toLowerCase();
        if (code.isEmpty || code == 'none' || code == 'other') continue;
        counts[code] = (counts[code] ?? 0) + 1;
      }
    }
    const priority = ['id', 'en', 'ja', 'ko', 'zh', 'all'];
    final list = counts.keys.toList()
      ..sort((a, b) {
        final pa = priority.indexOf(a);
        final pb = priority.indexOf(b);
        if (pa != -1 && pb != -1) return pa.compareTo(pb);
        if (pa != -1) return -1;
        if (pb != -1) return 1;
        return (counts[b] ?? 0).compareTo(counts[a] ?? 0);
      });
    return list;
  }

  String _formatLangBadge(List<String> langs) {
    final clean = langs
        .map((l) => l.toUpperCase())
        .where((l) => l != 'NONE' && l != 'OTHER')
        .toList();
    if (clean.isEmpty) return 'ALL';
    if (clean.length <= 3) return clean.join(', ');
    return 'MULTI (${clean.length})';
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final q = _query.trim().toLowerCase();
    final langsList = _availableLanguages();
    final filtered = _extensions.where((e) {
      if (_hideNsfw && e.nsfw) return false;
      if (_selectedLang != 'all') {
        final matchesLang = e.langs.any((l) {
          final lower = l.toLowerCase();
          return lower == _selectedLang ||
              lower == 'all' ||
              lower.startsWith('$_selectedLang-');
        });
        if (!matchesLang) return false;
      }
      if (q.isEmpty) return true;
      return e.name.toLowerCase().contains(q) ||
          e.baseUrl.toLowerCase().contains(q) ||
          e.langs.any((l) => l.toLowerCase().contains(q));
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  decoration: InputDecoration(
                    hintText: 'Search extensions (${filtered.length})...',
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                    border: const OutlineInputBorder(),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, size: 18),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _query = '');
                            },
                          )
                        : null,
                  ),
                  onChanged: (v) => setState(() => _query = v),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Import JSON',
                onPressed: _importJsonDialog,
                icon: const Icon(Icons.code),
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
              padding: const EdgeInsets.symmetric(horizontal: 12),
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
        if (langsList.isNotEmpty)
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: const Text('All'),
                    selected: _selectedLang == 'all',
                    onSelected: (_) => setState(() => _selectedLang = 'all'),
                  ),
                ),
                for (final code in langsList)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(code.toUpperCase()),
                      selected: _selectedLang == code,
                      onSelected: (_) => setState(() => _selectedLang = code),
                    ),
                  ),
              ],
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
                                  ? 'Tap + Repo to add an extension repository URL (index.pb / index.min.json / index.json) or JSON to paste an extension pack. Sources install directly inside Koma with no extra APKs.'
                                  : 'No matching extensions found.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white70),
                            ),
                          ),
                        )
                      : RefreshIndicator(
                          onRefresh: _loadReposAndExtensions,
                          child: ListView.builder(
                            itemCount: filtered.length,
                            itemBuilder: (_, idx) {
                              final ext = filtered[idx];
                              final installedVer = _installedVersions[ext.id];
                              final host =
                                  (Uri.tryParse(ext.baseUrl)?.host ?? '')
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
                                      _formatLangBadge(ext.langs),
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
        ),
      ],
    );
  }
}
