import 'dart:convert';

import 'package:flutter/material.dart';

import '../../engine/custom_source.dart';
import '../../engine/manga_source.dart';
import '../../engine/source_extension.dart';
import '../../services/local_db.dart';
import '../../services/source_catalog_service.dart';
import 'extension_repos_screen.dart';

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
  final VoidCallback? onFilterChanged;

  const ExtensionsTab({super.key, this.onFilterChanged});

  @override
  State<ExtensionsTab> createState() => ExtensionsTabState();
}

class ExtensionsTabState extends State<ExtensionsTab>
    with AutomaticKeepAliveClientMixin {
  final TextEditingController _searchCtrl = TextEditingController();
  List<String> _repos = [];
  List<SourceExtensionConfig> _extensions = [];
  Map<String, String?> _installedVersions = {};
  Set<String> _installedHosts = {};
  Set<String> _collapsedGroups = {};
  final Set<String> _busyIds = {};
  final Set<String> _selectedLangs = {};
  String _query = '';
  bool _hideNsfw = false;
  bool _loading = false;
  String? _error;

  bool get hasLanguageFilter => _selectedLangs.isNotEmpty;

  Future<void> openLanguageFilter() async {
    await _openLanguageChecklist(_availableLanguages());
  }

  Future<void> openReposScreen() => _openReposScreen();

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _initAndLoad();
    SourceCatalogService.instance.sourcesRevision.addListener(
      _refreshInstalledState,
    );
    SourceCatalogService.instance.reposRevision.addListener(
      _loadReposAndExtensions,
    );
  }

  @override
  void dispose() {
    SourceCatalogService.instance.sourcesRevision.removeListener(
      _refreshInstalledState,
    );
    SourceCatalogService.instance.reposRevision.removeListener(
      _loadReposAndExtensions,
    );
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _initAndLoad() async {
    final saved = await LocalDb.instance.getSetting('extension_filter_langs', '');
    if (saved.isNotEmpty) {
      try {
        final list = jsonDecode(saved);
        if (list is List) {
          _selectedLangs
            ..clear()
            ..addAll(list.map((e) => e.toString().toLowerCase()));
        }
      } catch (_) {}
    }
    _collapsedGroups = await LocalDb.instance.getCollapsedGroups('extensions');
    widget.onFilterChanged?.call();
    await _loadReposAndExtensions();
  }

  Future<void> _saveSelectedLangs() async {
    await LocalDb.instance.setSetting(
      'extension_filter_langs',
      jsonEncode(_selectedLangs.toList()..sort()),
    );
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

  Future<void> _openReposScreen() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const ExtensionReposScreen()),
    );
    if (changed == true) {
      await _loadReposAndExtensions();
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

  List<({String code, int count})> _availableLanguages() {
    final counts = <String, int>{};
    for (final ext in _extensions) {
      if (_hideNsfw && ext.nsfw) continue;
      for (final raw in ext.langs) {
        final code = raw.toLowerCase();
        if (code.isEmpty ||
            code == 'all' ||
            code == 'none' ||
            code == 'other') {
          continue;
        }
        counts[code] = (counts[code] ?? 0) + 1;
      }
    }
    const priority = ['id', 'en', 'ja', 'ko', 'zh', 'es', 'fr', 'pt-br', 'ru'];
    final list = counts.entries
        .map((e) => (code: e.key, count: e.value))
        .toList()
      ..sort((a, b) {
        final pa = priority.indexOf(a.code);
        final pb = priority.indexOf(b.code);
        if (pa != -1 && pb != -1) return pa.compareTo(pb);
        if (pa != -1) return -1;
        if (pb != -1) return 1;
        final byCount = b.count.compareTo(a.count);
        return byCount != 0 ? byCount : a.code.compareTo(b.code);
      });
    return list;
  }

  String _langLabel(String code) {
    const names = <String, String>{
      'id': 'Indonesia (ID)',
      'en': 'English (EN)',
      'ja': 'Japanese (JA)',
      'ko': 'Korean (KO)',
      'zh': 'Chinese (ZH)',
      'zh-hans': 'Chinese Simplified (ZH-HANS)',
      'zh-hant': 'Chinese Traditional (ZH-HANT)',
      'es': 'Spanish (ES)',
      'es-419': 'Spanish LatAm (ES-419)',
      'fr': 'French (FR)',
      'de': 'German (DE)',
      'it': 'Italian (IT)',
      'pt': 'Portuguese (PT)',
      'pt-br': 'Portuguese BR (PT-BR)',
      'ru': 'Russian (RU)',
      'th': 'Thai (TH)',
      'vi': 'Vietnamese (VI)',
      'ar': 'Arabic (AR)',
      'tr': 'Turkish (TR)',
      'pl': 'Polish (PL)',
      'af': 'Afrikaans (AF)',
      'am': 'Amharic (AM)',
      'az': 'Azerbaijani (AZ)',
      'be': 'Belarusian (BE)',
      'bg': 'Bulgarian (BG)',
      'bn': 'Bengali (BN)',
      'ca': 'Catalan (CA)',
      'ceb': 'Cebuano (CEB)',
      'cs': 'Czech (CS)',
      'da': 'Danish (DA)',
      'el': 'Greek (EL)',
      'eo': 'Esperanto (EO)',
      'et': 'Estonian (ET)',
      'eu': 'Basque (EU)',
      'fa': 'Persian (FA)',
      'fi': 'Finnish (FI)',
      'fil': 'Filipino (FIL)',
      'ga': 'Irish (GA)',
      'gl': 'Galician (GL)',
      'he': 'Hebrew (HE)',
      'hi': 'Hindi (HI)',
      'hr': 'Croatian (HR)',
      'ht': 'Haitian Creole (HT)',
      'hu': 'Hungarian (HU)',
      'hy': 'Armenian (HY)',
      'jv': 'Javanese (JV)',
      'ka': 'Georgian (KA)',
      'kk': 'Kazakh (KK)',
      'km': 'Khmer (KM)',
      'kn': 'Kannada (KN)',
      'ku': 'Kurdish (KU)',
      'la': 'Latin (LA)',
      'lt': 'Lithuanian (LT)',
      'lv': 'Latvian (LV)',
      'mk': 'Macedonian (MK)',
      'ml': 'Malayalam (ML)',
      'mn': 'Mongolian (MN)',
      'ms': 'Malay (MS)',
      'my': 'Burmese (MY)',
      'ne': 'Nepali (NE)',
      'nl': 'Dutch (NL)',
      'no': 'Norwegian (NO)',
      'ro': 'Romanian (RO)',
      'sk': 'Slovak (SK)',
      'sl': 'Slovenian (SL)',
      'sq': 'Albanian (SQ)',
      'sr': 'Serbian (SR)',
      'sv': 'Swedish (SV)',
      'ta': 'Tamil (TA)',
      'te': 'Telugu (TE)',
      'tl': 'Tagalog (TL)',
      'uk': 'Ukrainian (UK)',
      'ur': 'Urdu (UR)',
      'uz': 'Uzbek (UZ)',
      'all': 'Multi-Language',
    };
    return names[code.toLowerCase()] ?? code.toUpperCase();
  }

  Future<void> _openLanguageChecklist(
    List<({String code, int count})> langsList,
  ) async {
    final temp = Set<String>.from(_selectedLangs);
    final applied = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final maxH = MediaQuery.of(ctx).size.height * 0.55;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.translate, color: Colors.tealAccent),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Filter Languages',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => setSheetState(() => temp.clear()),
                        child: const Text('Clear (All)'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxH),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: langsList.length,
                      itemBuilder: (_, idx) {
                        final entry = langsList[idx];
                        return CheckboxListTile(
                          dense: true,
                          value: temp.contains(entry.code),
                          title: Text('${_langLabel(entry.code)} (${entry.count})'),
                          onChanged: (checked) => setSheetState(() {
                            if (checked == true) {
                              temp.add(entry.code);
                            } else {
                              temp.remove(entry.code);
                            }
                          }),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: const Text('Apply'),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (applied == true) {
      setState(() {
        _selectedLangs
          ..clear()
          ..addAll(temp);
      });
      await _saveSelectedLangs();
      widget.onFilterChanged?.call();
    }
  }

  bool _isExtensionInstalled(SourceExtensionConfig ext) {
    if (_installedVersions.containsKey(ext.id)) return true;
    final host = (Uri.tryParse(ext.baseUrl)?.host ?? '')
        .replaceFirst(RegExp(r'^www\.'), '')
        .toLowerCase();
    return host.isNotEmpty && _installedHosts.contains(host);
  }

  bool _matchesSelectedLangs(SourceExtensionConfig ext) {
    if (_selectedLangs.isEmpty) return true;
    return ext.langs.any((l) {
      final lower = l.toLowerCase();
      return _selectedLangs.any(
        (sel) => lower == sel || lower.startsWith('$sel-'),
      );
    });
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

  List<_ExtensionSection> _buildSections(
    List<SourceExtensionConfig> filtered,
  ) {
    final installed = <SourceExtensionConfig>[];
    final byLang = <String, List<SourceExtensionConfig>>{};

    for (final ext in filtered) {
      if (_isExtensionInstalled(ext)) {
        installed.add(ext);
        continue;
      }
      String bucket;
      if (_selectedLangs.isNotEmpty) {
        final matched = ext.langs
            .map((l) => l.toLowerCase())
            .firstWhere(
              (l) => _selectedLangs.any(
                (sel) => l == sel || l.startsWith('$sel-'),
              ),
              orElse: () => ext.langs.first.toLowerCase(),
            );
        bucket = _selectedLangs.firstWhere(
          (sel) => matched == sel || matched.startsWith('$sel-'),
          orElse: () => matched,
        );
      } else {
        bucket = ext.langs.isNotEmpty ? ext.langs.first.toLowerCase() : 'all';
        if (bucket == 'none' || bucket == 'other') bucket = 'all';
      }
      byLang.putIfAbsent(bucket, () => []).add(ext);
    }

    int alphaCompare(SourceExtensionConfig a, SourceExtensionConfig b) =>
        a.name.toLowerCase().compareTo(b.name.toLowerCase());

    installed.sort(alphaCompare);
    for (final list in byLang.values) {
      list.sort(alphaCompare);
    }

    const priority = ['id', 'en', 'ja', 'ko', 'zh'];
    final langKeys = byLang.keys.toList()
      ..sort((a, b) {
        if (a == 'all') return 1;
        if (b == 'all') return -1;
        final pa = priority.indexOf(a);
        final pb = priority.indexOf(b);
        if (pa != -1 && pb != -1) return pa.compareTo(pb);
        if (pa != -1) return -1;
        if (pb != -1) return 1;
        return a.compareTo(b);
      });

    final sections = <_ExtensionSection>[];
    if (installed.isNotEmpty) {
      sections.add(
        _ExtensionSection(
          key: 'installed',
          title: 'Installed (${installed.length})',
          isInstalledGroup: true,
          items: installed,
        ),
      );
    }
    for (final code in langKeys) {
      final list = byLang[code]!;
      sections.add(
        _ExtensionSection(
          key: code,
          title: '${_langLabel(code)} (${list.length})',
          isInstalledGroup: false,
          items: list,
        ),
      );
    }
    return sections;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final q = _query.trim().toLowerCase();
    final filtered = _extensions.where((e) {
      if (_hideNsfw && e.nsfw) return false;
      if (!_matchesSelectedLangs(e)) return false;
      if (q.isEmpty) return true;
      return e.name.toLowerCase().contains(q) ||
          e.baseUrl.toLowerCase().contains(q) ||
          e.langs.any((l) => l.toLowerCase().contains(q));
    }).toList();
    final sections = _buildSections(filtered);
    final flatRows = <_FlatExtensionRow>[];
    for (final sec in sections) {
      final expanded = !_collapsedGroups.contains(sec.key);
      flatRows.add(_FlatExtensionRow.header(sec, expanded));
      if (expanded) {
        for (final ext in sec.items) {
          flatRows.add(_FlatExtensionRow.ext(ext));
        }
      }
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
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
                  : flatRows.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              _repos.isEmpty
                                  ? 'No repositories added yet.\nTap the repository icon in the top bar or go to Settings -> Extension Repositories to add one.'
                                  : 'No matching extensions found.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white70),
                            ),
                          ),
                        )
                      : RefreshIndicator(
                          onRefresh: _loadReposAndExtensions,
                          child: ListView.builder(
                            padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                            itemCount: flatRows.length,
                            itemBuilder: (_, idx) {
                              final row = flatRows[idx];
                              final sec = row.section;
                              if (sec != null) {
                                return Card(
                                  margin: const EdgeInsets.only(top: 8, bottom: 2),
                                  child: ListTile(
                                    dense: true,
                                    leading: Icon(
                                      sec.isInstalledGroup
                                          ? Icons.download_done
                                          : Icons.translate,
                                      size: 20,
                                      color: Colors.tealAccent,
                                    ),
                                    title: Text(
                                      sec.title,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 15,
                                      ),
                                    ),
                                    trailing: Icon(
                                      row.expanded
                                          ? Icons.expand_less
                                          : Icons.expand_more,
                                    ),
                                    onTap: () {
                                      setState(() {
                                        if (row.expanded) {
                                          _collapsedGroups.add(sec.key);
                                        } else {
                                          _collapsedGroups.remove(sec.key);
                                        }
                                      });
                                      LocalDb.instance
                                          .setGroupCollapsed(
                                            'extensions',
                                            sec.key,
                                            row.expanded,
                                          )
                                          .ignore();
                                    },
                                  ),
                                );
                              }
                              return _buildExtensionTile(row.extension!);
                            },
                          ),
                        ),
        ),
      ],
    );
  }

  Widget _buildExtensionTile(SourceExtensionConfig ext) {
    final installedVer = _installedVersions[ext.id];
    final host = (Uri.tryParse(ext.baseUrl)?.host ?? '')
        .replaceFirst(RegExp(r'^www\.'), '')
        .toLowerCase();
    final isInstalled = _isExtensionInstalled(ext);
    final hasUpdate = installedVer != null && installedVer != ext.version;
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
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : OutlinedButton(
              onPressed: () => _toggleInstall(ext),
              child: Text(
                hasUpdate
                    ? 'Update'
                    : (isInstalled ? 'Uninstall' : 'Install'),
              ),
            ),
    );
  }
}

class _ExtensionSection {
  final String key;
  final String title;
  final bool isInstalledGroup;
  final List<SourceExtensionConfig> items;

  const _ExtensionSection({
    required this.key,
    required this.title,
    required this.isInstalledGroup,
    required this.items,
  });
}

class _FlatExtensionRow {
  final _ExtensionSection? section;
  final bool expanded;
  final SourceExtensionConfig? extension;

  const _FlatExtensionRow.header(this.section, this.expanded)
      : extension = null;
  const _FlatExtensionRow.ext(this.extension)
      : section = null,
        expanded = false;
}
