import 'package:flutter/material.dart';

import '../models/manga.dart';
import '../services/api_client.dart';
import '../services/app_logger.dart';
import '../services/feed_service.dart';
import '../services/local_db.dart';
import '../services/source_catalog_service.dart';
import '../widgets/manga_collection_view.dart';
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
  BrowseLayoutMode _layout = BrowseLayoutMode.grid;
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
    ApiClient.instance.langsRevision.addListener(_onLangsChanged);
    ApiClient.instance.nsfwRevision.addListener(_onNsfwChanged);
  }

  @override
  void dispose() {
    ApiClient.instance.sourcesRevision.removeListener(_onSourcesChanged);
    ApiClient.instance.langsRevision.removeListener(_onLangsChanged);
    ApiClient.instance.nsfwRevision.removeListener(_onNsfwChanged);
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

  void _onLangsChanged() {
    _initAndLoad();
  }

  void _onNsfwChanged() {
    LocalDb.instance.getSetting('hide_nsfw', 'false').then((val) {
      if (mounted) {
        setState(() => _filter.hideNsfw = val == 'true');
      }
    });
  }

  Future<void> _initAndLoad() async {
    final savedLayout = await LocalDb.instance.getSetting('browse_layout', 'grid');
    final hideNsfw = await LocalDb.instance.getSetting('hide_nsfw', 'false');
    if (mounted) {
      setState(() {
        _layout = BrowseLayoutMode.fromString(savedLayout);
        _filter.hideNsfw = hideNsfw == 'true';
      });
    }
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
      final list = await SourceCatalogService.instance.getSources();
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
    if (_sources.isEmpty || _filter.selectedSources.isEmpty) {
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
      final result = await FeedService.instance.getMangaList(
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
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              _scrollCtrl.hasClients &&
              _scrollCtrl.position.maxScrollExtent <= 0 &&
              _hasMore &&
              !_loadingMore) {
            _loadMoreManga();
          }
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
      final result = await FeedService.instance.getMangaList(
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

  Future<void> _refreshAll() async {
    FeedService.instance.clearListCache();
    await _loadSources();
    await _loadManga();
  }

  Future<void> _cycleLayout() async {
    final next = _layout.next;
    setState(() => _layout = next);
    await LocalDb.instance.setSetting('browse_layout', next.name);
  }

  void _openFilterSheet() {
    showMangaFilterSheet(
      context: context,
      items: _items,
      filter: _filter,
      availableSources: _sources,
      showGenres: false,
      onChanged: () {
        LocalDb.instance
            .setSetting('hide_nsfw', _filter.hideNsfw.toString())
            .ignore();
        ApiClient.instance.nsfwRevision.value++;
        setState(() {});
      },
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
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
            onPressed: _loading ? null : _refreshAll,
          ),
          IconButton(
            icon: Icon(_layout.icon),
            tooltip: _layout.label,
            onPressed: _cycleLayout,
          ),
          IconButton(
            icon: Icon(
              Icons.tune,
              color: _filter.isActive ? cs.primary : null,
            ),
            tooltip: 'Filters',
            onPressed: _openFilterSheet,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            child: TextField(
              controller: _searchCtrl,
              textInputAction: TextInputAction.search,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _loadManga(),
              decoration: InputDecoration(
                hintText: _filter.selectedSources.isEmpty
                    ? 'Select sources in Filters to search...'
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
              onRefresh: _refreshAll,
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

    if (_filter.selectedSources.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(32),
        children: [
          const SizedBox(height: 60),
          const Icon(Icons.tune, size: 56, color: Colors.grey),
          const SizedBox(height: 16),
          const Text(
            'No dashboard sources selected',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          const Text(
            'Select which installed sources to show on Dashboard, or browse individual websites in the Sources tab.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey),
          ),
          const SizedBox(height: 16),
          Center(
            child: FilledButton.icon(
              onPressed: _openFilterSheet,
              icon: const Icon(Icons.tune),
              label: const Text('Select Sources'),
            ),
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

    return MangaCollectionView(
      items: visible,
      layout: _layout,
      controller: _scrollCtrl,
      showSourceBadges: true,
      loadingMore: _loadingMore,
      onTap: (item) {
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
  }
}
