import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../engine/compare.dart';
import '../models/manga.dart';
import '../services/api_client.dart';
import '../services/app_logger.dart';
import '../services/local_db.dart';
import 'manga_detail_screen.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  List<SourceStatusInfo> _sources = [];
  List<MangaSummary> _items = [];
  List<String> _warnings = [];
  List<String> _selectedLangs = ['id', 'en'];
  final Set<String> _includedGenres = {}; // normalized genre keys to include
  final Set<String> _excludedGenres = {}; // normalized genre keys to exclude
  bool _genreMatchAll = false; // false = OR, true = AND
  RangeValues _chapterRange = const RangeValues(0, 1000);
  String _selectedSource = 'all';
  String _typeFilter = 'All';
  String _sortBy = 'Default';
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _initAndLoad();
    ApiClient.instance.sourcesRevision.addListener(_onSourcesChanged);
  }

  @override
  void dispose() {
    ApiClient.instance.sourcesRevision.removeListener(_onSourcesChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onSourcesChanged() {
    _loadSources().then((_) => _loadManga());
  }

  Future<void> _initAndLoad() async {
    final savedLangs = await LocalDb.instance.getSetting('langs', 'id,en');
    _selectedLangs = savedLangs
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    await _loadSources();
    await _loadManga();
  }

  Future<void> _loadSources() async {
    try {
      final list = await ApiClient.instance.getSources();
      if (mounted) {
        setState(() {
          _sources = list;
          if (_selectedSource != 'all' &&
              !_sources.any((s) => s.id == _selectedSource)) {
            _selectedSource = 'all';
          }
        });
      }
    } catch (e) {
      AppLogger.instance.warn('DASHBOARD', 'Could not fetch sources: $e');
    }
  }

  Future<void> _loadManga() async {
    if (_sources.isEmpty) {
      if (mounted) {
        setState(() {
          _items = [];
          _warnings = [];
          _loading = false;
          _error = null;
        });
      }
      return;
    }

    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final result = await ApiClient.instance.getMangaList(
        source: _selectedSource,
        query: _searchCtrl.text,
        langs: _selectedLangs,
        compare: true,
      );
      if (mounted) {
        setState(() {
          _items = result.items;
          _warnings = result.warnings;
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

  Future<void> _toggleLang(String lang) async {
    final next = List<String>.from(_selectedLangs);
    if (next.contains(lang)) {
      if (next.length > 1) next.remove(lang);
    } else {
      next.add(lang);
    }
    setState(() => _selectedLangs = next);
    await LocalDb.instance.setSetting('langs', next.join(','));
    await _loadManga();
  }

  void _openFilterSheet() {
    String genreQuery = '';
    final sheetCtrl = DraggableScrollableController();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: DraggableScrollableSheet(
          controller: sheetCtrl,
          initialChildSize: 0.55,
          minChildSize: 0.35,
          maxChildSize: 0.92,
          expand: false,
          builder: (ctx, sheetScrollCtrl) => StatefulBuilder(
            builder: (ctx, setModalState) {
              final distinctGenres = collectDistinctGenres(_items);
              final filteredGenres = distinctGenres.entries.where((e) {
                if (genreQuery.trim().isEmpty) return true;
                return e.value
                    .toLowerCase()
                    .contains(genreQuery.trim().toLowerCase());
              }).toList();

              return ListView(
                controller: sheetScrollCtrl,
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
                children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: Colors.grey.shade600,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Filters',
                      style:
                          TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    TextButton(
                      onPressed: () {
                        setState(() {
                          _typeFilter = 'All';
                          _sortBy = 'Default';
                          _chapterRange = const RangeValues(0, 1000);
                          _includedGenres.clear();
                          _excludedGenres.clear();
                          _genreMatchAll = false;
                        });
                        setModalState(() {});
                      },
                      child: const Text('Reset'),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Expanded(
                      child: Text(
                        'Genres (tap: include -> exclude -> off)',
                        style: TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 13),
                      ),
                    ),
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: false, label: Text('OR')),
                        ButtonSegment(value: true, label: Text('AND')),
                      ],
                      selected: {_genreMatchAll},
                      onSelectionChanged: (val) {
                        setState(() => _genreMatchAll = val.first);
                        setModalState(() {});
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  onTap: () {
                    if (sheetCtrl.isAttached) {
                      sheetCtrl.animateTo(
                        0.88,
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOut,
                      );
                    }
                  },
                  onChanged: (v) => setModalState(() => genreQuery = v),
                  decoration: InputDecoration(
                    hintText: 'Search genres...',
                    prefixIcon: const Icon(Icons.search, size: 18),
                    isDense: true,
                    filled: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
                const SizedBox(height: 10),
                if (distinctGenres.isEmpty)
                  const Text(
                    'No genres loaded yet from active sources.',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  )
                else if (filteredGenres.isEmpty)
                  const Text(
                    'No matching genres.',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  )
                else
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: filteredGenres.map((entry) {
                      final key = entry.key;
                      final isIncluded = _includedGenres.contains(key);
                      final isExcluded = _excludedGenres.contains(key);

                      Color? bg;
                      Color border = Colors.grey.shade700;
                      IconData? icon;
                      if (isIncluded) {
                        bg = Colors.green.withValues(alpha: 0.25);
                        border = Colors.greenAccent.shade400;
                        icon = Icons.check;
                      } else if (isExcluded) {
                        bg = Colors.red.withValues(alpha: 0.25);
                        border = Colors.redAccent.shade200;
                        icon = Icons.close;
                      }

                      return InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () {
                          setState(() {
                            if (!isIncluded && !isExcluded) {
                              _includedGenres.add(key);
                            } else if (isIncluded) {
                              _includedGenres.remove(key);
                              _excludedGenres.add(key);
                            } else {
                              _excludedGenres.remove(key);
                            }
                          });
                          setModalState(() {});
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: bg ?? Colors.white.withValues(alpha: 0.05),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: border),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (icon != null) ...[
                                Icon(icon, size: 14, color: border),
                                const SizedBox(width: 4),
                              ],
                              Text(
                                entry.value,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: (isIncluded || isExcluded)
                                      ? border
                                      : Colors.white,
                                  fontWeight: (isIncluded || isExcluded)
                                      ? FontWeight.w600
                                      : FontWeight.normal,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Chapters (Min - Max)',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    Text(
                      '${_chapterRange.start.round()} - ${_chapterRange.end >= 1000 ? '1000+' : _chapterRange.end.round()}',
                      style: const TextStyle(
                          fontSize: 12, color: Colors.tealAccent),
                    ),
                  ],
                ),
                RangeSlider(
                  values: _chapterRange,
                  min: 0,
                  max: 1000,
                  divisions: 20,
                  labels: RangeLabels(
                    '${_chapterRange.start.round()}',
                    _chapterRange.end >= 1000
                        ? '1000+'
                        : '${_chapterRange.end.round()}',
                  ),
                  onChanged: (values) {
                    setState(() => _chapterRange = values);
                    setModalState(() {});
                  },
                ),
                const SizedBox(height: 10),
                const Text('Type',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: ['All', 'Manga', 'Manhwa', 'Manhua'].map((t) {
                    return ChoiceChip(
                      label: Text(t),
                      selected: _typeFilter == t,
                      onSelected: (_) {
                        setState(() => _typeFilter = t);
                        setModalState(() {});
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 14),
                const Text('Sort By',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    'Default',
                    'Last Updated',
                    'Most Chapters',
                    'Most Popular',
                  ].map((s) {
                    return ChoiceChip(
                      label: Text(s),
                      selected: _sortBy == s,
                      onSelected: (_) {
                        setState(() => _sortBy = s);
                        setModalState(() {});
                      },
                    );
                  }).toList(),
                ),
              ],
            );
          },
        ),
      ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Koma'),
        actions: [
          IconButton(
            icon: Icon(
              Icons.tune,
              color: (_typeFilter != 'All' ||
                      _sortBy != 'Default' ||
                      _chapterRange.start > 0 ||
                      _chapterRange.end < 1000 ||
                      _includedGenres.isNotEmpty ||
                      _excludedGenres.isNotEmpty)
                  ? cs.primary
                  : null,
            ),
            tooltip: 'Filters',
            onPressed: _openFilterSheet,
          ),
          _LangPill(
            label: 'ID',
            active: _selectedLangs.contains('id'),
            onTap: () => _toggleLang('id'),
          ),
          const SizedBox(width: 6),
          _LangPill(
            label: 'EN',
            active: _selectedLangs.contains('en'),
            onTap: () => _toggleLang('en'),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            child: TextField(
              controller: _searchCtrl,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _loadManga(),
              decoration: InputDecoration(
                hintText: _selectedSource == 'all'
                    ? 'Search & compare across all sites...'
                    : 'Search on $_selectedSource...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchCtrl.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchCtrl.clear();
                          _loadManga();
                        },
                      )
                    : null,
                filled: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(vertical: 0),
              ),
            ),
          ),
          if (_sources.isNotEmpty)
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: const Text('All (Best Match)'),
                      selected: _selectedSource == 'all',
                      onSelected: (_) {
                        setState(() => _selectedSource = 'all');
                        _loadManga();
                      },
                    ),
                  ),
                  ..._sources.map((src) {
                    final paused = src.pausedReason != null;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(paused ? '${src.name} (Paused)' : src.name),
                        selected: _selectedSource == src.id,
                        onSelected: (_) {
                          setState(() => _selectedSource = src.id);
                          _loadManga();
                        },
                      ),
                    );
                  }),
                ],
              ),
            ),
          if (_warnings.isNotEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: cs.errorContainer.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _warnings.join(' • '),
                style: TextStyle(fontSize: 11, color: cs.onErrorContainer),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () async {
                await _loadSources();
                await _loadManga();
              },
              child: _buildBody(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_sources.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(32),
        children: const [
          SizedBox(height: 60),
          Icon(Icons.extension_outlined, size: 56, color: Colors.grey),
          SizedBox(height: 16),
          Text(
            'No websites added yet',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          SizedBox(height: 8),
          Text(
            'Open the Sources tab below to install websites from the catalog or add a site URL.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey),
          ),
        ],
      );
    }

    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Icon(Icons.cloud_off, size: 48),
          const SizedBox(height: 12),
          const Text(
            'Could not load manga feed',
            textAlign: TextAlign.center,
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Text(
            _error!,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 16),
          Center(
            child: FilledButton.icon(
              onPressed: _loadManga,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry'),
            ),
          ),
        ],
      );
    }

    var visible = _typeFilter == 'All'
        ? List<MangaSummary>.from(_items)
        : _items.where((m) => m.mangaType == _typeFilter).toList();

    if (_excludedGenres.isNotEmpty) {
      visible = visible.where((m) {
        final itemKeys = m.genres.map(normalizeGenreKey).toSet();
        return !_excludedGenres.any(itemKeys.contains);
      }).toList();
    }

    if (_includedGenres.isNotEmpty) {
      visible = visible.where((m) {
        final itemKeys = m.genres.map(normalizeGenreKey).toSet();
        if (itemKeys.isEmpty) return false;
        if (_genreMatchAll) {
          return _includedGenres.every(itemKeys.contains);
        }
        return _includedGenres.any(itemKeys.contains);
      }).toList();
    }

    if (_chapterRange.start > 0 || _chapterRange.end < 1000) {
      visible = visible.where((m) {
        if (m.chapterNumber < _chapterRange.start) return false;
        if (_chapterRange.end < 1000 && m.chapterNumber > _chapterRange.end) {
          return false;
        }
        return true;
      }).toList();
    }

    if (_sortBy == 'Last Updated') {
      // Latest items from sources appear first; prioritize items with a recent chapter label
      visible.sort((a, b) {
        final aHas = (a.latestChapter != null && a.latestChapter!.isNotEmpty) ? 1 : 0;
        final bHas = (b.latestChapter != null && b.latestChapter!.isNotEmpty) ? 1 : 0;
        if (bHas != aHas) return bHas.compareTo(aHas);
        return 0;
      });
    } else if (_sortBy == 'Most Chapters') {
      visible.sort((a, b) => b.chapterNumber.compareTo(a.chapterNumber));
    } else if (_sortBy == 'Most Popular') {
      visible.sort((a, b) {
        final bySites = b.alternatives.length.compareTo(a.alternatives.length);
        if (bySites != 0) return bySites;
        return b.chapterNumber.compareTo(a.chapterNumber);
      });
    }

    if (visible.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(32),
        children: const [
          Center(child: Text('No manga found. Try another search or filter.')),
        ],
      );
    }

    return GridView.builder(
      padding: const EdgeInsets.all(12),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        childAspectRatio: 0.62,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
      ),
      itemCount: visible.length,
      itemBuilder: (context, index) {
        final item = visible[index];
        return _MangaCard(
          item: item,
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => MangaDetailScreen(
                  sourceId: item.sourceId,
                  mangaId: item.id,
                  initialTitle: item.title,
                  initialCover: item.coverUrl,
                  alternatives: item.alternatives,
                  langs: _selectedLangs,
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _LangPill extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _LangPill({
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: active ? cs.primaryContainer : cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: active ? cs.onPrimaryContainer : cs.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _MangaCard extends StatelessWidget {
  final MangaSummary item;
  final VoidCallback onTap;

  const _MangaCard({required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final headers = ApiClient.instance.imageHeadersFor(item.sourceId);

    return GestureDetector(
      onTap: onTap,
      child: Card(
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (item.coverUrl.isNotEmpty)
              CachedNetworkImage(
                imageUrl: item.coverUrl,
                httpHeaders: headers,
                fit: BoxFit.cover,
                placeholder: (_, __) => Container(color: Colors.black26),
                errorWidget: (_, __, ___) => const Center(
                  child: Icon(Icons.broken_image, size: 32),
                ),
              )
            else
              Container(
                color: Colors.black26,
                child: const Icon(Icons.menu_book, size: 40),
              ),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.85),
                    ],
                    stops: const [0.55, 1.0],
                  ),
                ),
              ),
            ),
            Positioned(
              top: 6,
              left: 6,
              right: 6,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _Badge(text: item.sourceName),
                  if (item.alternatives.length > 1)
                    _Badge(
                      text: '+${item.alternatives.length - 1} sites',
                      color: Colors.teal.shade700,
                    ),
                ],
              ),
            ),
            Positioned(
              left: 8,
              right: 8,
              bottom: 8,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.latestChapter ??
                        (item.mangaType != 'Unknown'
                            ? item.mangaType
                            : 'Tap to view'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: item.latestChapter != null
                          ? Colors.amber.shade300
                          : Colors.white60,
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final String text;
  final Color? color;

  const _Badge({required this.text, this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: (color ?? Colors.black).withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
