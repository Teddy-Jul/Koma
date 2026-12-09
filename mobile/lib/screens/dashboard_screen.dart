import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../models/manga.dart';
import '../services/api_client.dart';
import '../services/app_logger.dart';
import '../services/local_db.dart';
import '../widgets/manga_filter_sheet.dart';
import 'manga_detail_screen.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  List<SourceStatusInfo> _sources = [];
  List<MangaSummary> _items = [];
  List<String> _warnings = [];
  List<String> _selectedLangs = ['id', 'en'];
  final MangaFilterState _filter = MangaFilterState();
  int _page = 1;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScroll);
    _initAndLoad();
    ApiClient.instance.sourcesRevision.addListener(_onSourcesChanged);
  }

  @override
  void dispose() {
    ApiClient.instance.sourcesRevision.removeListener(_onSourcesChanged);
    _scrollCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollCtrl.hasClients) return;
    final pos = _scrollCtrl.position;
    if (pos.pixels >= pos.maxScrollExtent - 400 &&
        !_loading &&
        !_loadingMore &&
        _hasMore) {
      _loadMoreManga();
    }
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
    final savedSources =
        await LocalDb.instance.getSetting('dashboard_sources', '');
    _filter.selectedSources
      ..clear()
      ..addAll(savedSources
          .split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty));
    await _loadSources();
    await _loadManga();
  }

  Future<void> _loadSources() async {
    try {
      final list = await ApiClient.instance.getSources();
      if (mounted) {
        setState(() {
          _sources = list;
          final validIds = _sources.map((s) => s.id).toSet();
          _filter.selectedSources.removeWhere((id) => !validIds.contains(id));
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
        _page = 1;
        _hasMore = true;
      });
    }
    try {
      final result = await ApiClient.instance.getMangaList(
        source: 'all',
        query: _searchCtrl.text,
        langs: _selectedLangs,
        allowedSources: _filter.selectedSources,
        page: 1,
        compare: true,
      );
      if (mounted) {
        setState(() {
          _items = result.items;
          _warnings = result.warnings;
          _loading = false;
          _hasMore = result.items.isNotEmpty;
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

  Future<void> _loadMoreManga() async {
    if (_sources.isEmpty || _loadingMore || !_hasMore) return;
    setState(() => _loadingMore = true);
    final nextPage = _page + 1;
    try {
      final result = await ApiClient.instance.getMangaList(
        source: 'all',
        query: _searchCtrl.text,
        langs: _selectedLangs,
        allowedSources: _filter.selectedSources,
        page: nextPage,
        compare: true,
      );
      if (!mounted) return;
      final existingKeys = _items
          .map((m) => '${m.sourceId}:${m.id}:${m.title.toLowerCase()}')
          .toSet();
      final fresh = result.items
          .where((m) =>
              existingKeys.add('${m.sourceId}:${m.id}:${m.title.toLowerCase()}'))
          .toList();
      setState(() {
        _page = nextPage;
        _items = [..._items, ...fresh];
        _loadingMore = false;
        if (fresh.isEmpty) _hasMore = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _loadingMore = false);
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
    showMangaFilterSheet(
      context: context,
      items: _items,
      filter: _filter,
      availableSources: _sources,
      onChanged: () => setState(() {}),
      onSourcesChanged: () async {
        await LocalDb.instance.setSetting(
          'dashboard_sources',
          _filter.selectedSources.join(','),
        );
        await _loadManga();
      },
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
              color: _filter.isActive ? cs.primary : null,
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
                hintText: _filter.selectedSources.isEmpty
                    ? 'Search & compare across all sites...'
                    : 'Search across ${_filter.selectedSources.length} selected site(s)...',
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

    final visible = applyMangaFilters(_items, _filter);

    if (visible.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(32),
        children: const [
          Center(child: Text('No manga found. Try another search or filter.')),
        ],
      );
    }

    return Column(
      children: [
        Expanded(
          child: GridView.builder(
            controller: _scrollCtrl,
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
          ),
        ),
        if (_loadingMore)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.2),
            ),
          ),
      ],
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
