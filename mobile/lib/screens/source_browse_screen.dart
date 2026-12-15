import 'package:flutter/material.dart';

import '../engine/manga_source.dart';
import '../engine/webview_fetcher.dart';
import '../models/manga.dart';
import '../services/api_client.dart';
import '../services/local_db.dart';
import '../widgets/manga_collection_view.dart';
import '../widgets/manga_filter_sheet.dart';
import 'manga_detail_screen.dart';
import 'webview_screen.dart';

/// Dedicated screen when opening a single installed website from Sources.
class SourceBrowseScreen extends StatefulWidget {
  final SourceStatusInfo source;

  const SourceBrowseScreen({super.key, required this.source});

  @override
  State<SourceBrowseScreen> createState() => _SourceBrowseScreenState();
}

class _SourceBrowseScreenState extends State<SourceBrowseScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  List<MangaSummary> _items = [];
  List<String> _langs = ['id', 'en'];
  final MangaFilterState _filter = MangaFilterState();
  BrowseLayoutMode _layout = BrowseLayoutMode.grid;
  int _page = 1;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _enrichGen = 0;
  int _autoLoadAttempts = 0;
  String? _error;
  String? _warningBanner;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScroll);
    _initAndLoad();
  }

  @override
  void dispose() {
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
      _loadMore();
    }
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
    final saved = await LocalDb.instance.getSetting('langs', 'id,en');
    _langs = saved
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    await _load();
  }

  Future<void> _load({bool forceRefresh = false}) async {
    if (forceRefresh) {
      ApiClient.instance.clearCacheForSource(widget.source.id);
    }
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
        _warningBanner = null;
        _page = 1;
        _hasMore = true;
        _autoLoadAttempts = 0;
      });
    }
    try {
      final res = await ApiClient.instance
          .getMangaList(
            source: widget.source.id,
            query: _searchCtrl.text,
            langs: _langs,
            page: 1,
            compare: false,
          )
          .timeout(const Duration(seconds: 35));
      if (mounted) {
        setState(() {
          _items = res.items;
          _error = res.warnings.isNotEmpty && res.items.isEmpty
              ? res.warnings.join('\n')
              : null;
          _warningBanner = res.warnings.isNotEmpty && res.items.isNotEmpty
              ? res.warnings.first
              : null;
          _loading = false;
          _hasMore = res.items.isNotEmpty;
        });
        _enrichMissingChapters(res.items, reset: true);
        _maybeAutoLoadMoreForFilter();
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

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore) return;
    setState(() => _loadingMore = true);
    final nextPage = _page + 1;
    try {
      final res = await ApiClient.instance.getMangaList(
        source: widget.source.id,
        query: _searchCtrl.text,
        langs: _langs,
        page: nextPage,
        compare: false,
      );
      if (!mounted) return;
      final existingIds = _items.map((m) => m.id).toSet();
      final fresh =
          res.items.where((m) => existingIds.add(m.id)).toList();
      setState(() {
        _page = nextPage;
        _items = [..._items, ...fresh];
        _loadingMore = false;
        if (fresh.isEmpty) _hasMore = false;
      });
      _enrichMissingChapters(fresh);
      _maybeAutoLoadMoreForFilter();
    } catch (_) {
      if (mounted) {
        setState(() => _loadingMore = false);
      }
    }
  }

  void _enrichMissingChapters(
    List<MangaSummary> candidates, {
    bool reset = false,
  }) {
    final gen = reset ? ++_enrichGen : _enrichGen;
    final queue = candidates
        .where((m) =>
            m.latestChapter == null ||
            m.latestChapter!.isEmpty ||
            m.genres.isEmpty ||
            m.mangaType == 'Unknown')
        .take(30)
        .toList();
    if (queue.isEmpty) return;

    var qIdx = 0;
    Future<void> runWorker() async {
      while (qIdx < queue.length && mounted && gen == _enrichGen) {
        final item = queue[qIdx++];
        try {
          final detail = await ApiClient.instance
              .getMangaDetail(
                sourceId: item.sourceId,
                mangaId: item.id,
                langs: _langs,
              )
              .timeout(const Duration(seconds: 8));
          if (!mounted || gen != _enrichGen) return;
          final existingLatest = (item.latestChapter ?? '').trim().toLowerCase();
          final isOneshotResult = detail.chapters.length == 1 &&
              ((detail.chapters.first.title ?? '')
                      .toLowerCase()
                      .startsWith('oneshot') ||
                  (detail.chapters.first.title ?? '')
                      .toLowerCase()
                      .startsWith('single issue'));
          final hasNewChapters =
              ((item.latestChapter == null || item.latestChapter!.isEmpty) ||
                  (isOneshotResult &&
                      !existingLatest.contains('page'))) &&
              detail.chapters.isNotEmpty;
          final hasNewGenres = item.genres.isEmpty && detail.genres.isNotEmpty;
          final hasNewType =
              item.mangaType == 'Unknown' && detail.mangaType != 'Unknown';
          if (hasNewChapters || hasNewGenres || hasNewType) {
            final latest = detail.chapters.isNotEmpty ? detail.chapters.first : null;
            final latestTitle = latest?.title ?? '';
            String? singleIssueLabel;
            if (detail.chapters.length == 1 &&
                (latestTitle.toLowerCase().startsWith('single issue') ||
                    latestTitle.toLowerCase().startsWith('oneshot'))) {
              final pm = RegExp(r'(\d+)\s*pages?', caseSensitive: false)
                  .firstMatch(latestTitle);
              if (pm != null) {
                singleIssueLabel = '${pm.group(1)} pages';
              } else {
                try {
                  final cp = await ApiClient.instance
                      .getChapterPages(
                        sourceId: item.sourceId,
                        chapterId: latest!.id,
                        mangaId: item.id,
                      )
                      .timeout(const Duration(seconds: 6));
                  if (cp.pages.isNotEmpty) {
                    singleIssueLabel = '${cp.pages.length} pages';
                  }
                } on CloudflareChallengeException catch (ce) {
          qIdx = queue.length;
          if (mounted && gen == _enrichGen) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(ce.message),
                action: SnackBarAction(
                  label: 'Open in WebView',
                  onPressed: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => WebViewScreen(
                          url: widget.source.baseUrl,
                          title: widget.source.name,
                        ),
                      ),
                    );
                    ApiClient.instance.clearCacheForSource(widget.source.id);
                    _load(forceRefresh: true);
                  },
                ),
              ),
            );
          }
          return;
        } catch (_) {}
              }
              singleIssueLabel ??= 'Oneshot';
            }
            final num = latest != null
                ? (double.tryParse(latest.number) ?? 0.0)
                : item.chapterNumber;
            final updated = item.copyWith(
              latestChapter: hasNewChapters
                  ? (singleIssueLabel ?? 'Chapter ${latest!.number}')
                  : null,
              chapterNumber: hasNewChapters ? num : null,
              mangaType: hasNewType ? detail.mangaType : null,
              genres: hasNewGenres ? detail.genres : null,
            );
            setState(() {
              _items = [
                for (final cur in _items)
                  if (cur.id == item.id && cur.sourceId == item.sourceId)
                    updated
                  else
                    cur,
              ];
            });
          }
        } on CloudflareChallengeException catch (ce) {
          qIdx = queue.length;
          if (mounted && gen == _enrichGen) {
            setState(() => _warningBanner = ce.message);
          }
          return;
        } catch (e) {
          final msg = e.toString();
          if (msg.contains('429') || msg.toLowerCase().contains('rate limit')) {
            qIdx = queue.length;
            if (mounted && gen == _enrichGen) {
              setState(() => _warningBanner =
                  'Rate limited by site (429). Wait a moment before refreshing.');
            }
            return;
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 350));
      }
    }

    runWorker().ignore();
  }

  Future<void> _cycleLayout() async {
    final next = _layout.next;
    setState(() => _layout = next);
    await LocalDb.instance.setSetting('browse_layout', next.name);
  }

  void _openFilterSheet() {
    final source = SourceRegistry.instance.get(widget.source.id);
    showMangaFilterSheet(
      context: context,
      items: _items,
      filter: _filter,
      sortOptions: source?.availableSortsFor(_items),
      onChanged: () {
        LocalDb.instance
            .setSetting('hide_nsfw', _filter.hideNsfw.toString())
            .ignore();
        if (source != null &&
            (source.activeSort != _filter.sortBy ||
                source.activeType != _filter.typeFilter)) {
          final prevSort = source.activeSort;
          final prevType = source.activeType;
          final hadServerType = source.hasServerType(prevType);
          source.activeSort = _filter.sortBy;
          source.activeType = _filter.typeFilter;
          if (source.hasServerSort(_filter.sortBy) ||
              source.hasServerSort(prevSort) ||
              source.hasServerType(_filter.typeFilter) ||
              hadServerType) {
            _load(forceRefresh: true);
            return;
          }
        }
        setState(() {});
        _autoLoadAttempts = 0;
        if (_filter.hideNsfw) {
          _enrichMissingChapters(_items, reset: true);
        }
        _maybeAutoLoadMoreForFilter();
      },
    );
  }

  void _onTypeChipSelected(String type) {
    if (_filter.typeFilter == type) return;
    setState(() => _filter.typeFilter = type);
    final source = SourceRegistry.instance.get(widget.source.id);
    if (source != null) {
      final prevType = source.activeType;
      final hadServerType = source.hasServerType(prevType);
      source.activeType = type;
      if (source.hasServerType(type) || hadServerType) {
        _load(forceRefresh: true);
        return;
      }
    }
    _autoLoadAttempts = 0;
    if (type != 'All') {
      _enrichMissingChapters(_items, reset: true);
    }
    _maybeAutoLoadMoreForFilter();
  }

  void _maybeAutoLoadMoreForFilter() {
    if (!mounted || _loading || _loadingMore || !_hasMore) return;
    if (_filter.typeFilter == 'All' &&
        !_filter.hideNsfw &&
        _filter.includedGenres.isEmpty &&
        _filter.excludedGenres.isEmpty) {
      return;
    }
    if (_autoLoadAttempts >= 5) return;
    final visibleCount = applyMangaFilters(_items, _filter).length;
    if (visibleCount < 10) {
      _autoLoadAttempts++;
      _loadMore();
    }
  }

  Future<void> _openWebView() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => WebViewScreen(
          url: widget.source.baseUrl,
          title: widget.source.name,
        ),
      ),
    );
    ApiClient.instance.clearCacheForSource(widget.source.id);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final filtered = applyMangaFilters(_items, _filter);

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.source.name),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
            onPressed: _loading ? null : () => _load(forceRefresh: true),
          ),
          IconButton(
            icon: Icon(_layout.icon),
            tooltip: _layout.label,
            onPressed: _cycleLayout,
          ),
          IconButton(
            icon: const Icon(Icons.public),
            tooltip: 'Open in WebView',
            onPressed: _openWebView,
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
              onSubmitted: (_) => _load(),
              decoration: InputDecoration(
                hintText: 'Search on ${widget.source.name}...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchCtrl.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchCtrl.clear();
                          _load();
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
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: ['All', 'Manga', 'Manhwa', 'Manhua'].map((t) {
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(t),
                    selected: _filter.typeFilter == t,
                    onSelected: (_) => _onTypeChipSelected(t),
                  ),
                );
              }).toList(),
            ),
          ),
          if (_warningBanner != null && _error == null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(12, 6, 12, 2),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.amber.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.amber.withValues(alpha: 0.4)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      size: 18, color: Colors.amber),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _warningBanner!,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  TextButton(
                    onPressed: _openWebView,
                    child: const Text('WebView'),
                  ),
                ],
              ),
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => _load(forceRefresh: true),
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? ListView(
                          padding: const EdgeInsets.all(24),
                          children: [
                            Text(_error!, textAlign: TextAlign.center),
                            const SizedBox(height: 12),
                            Center(
                              child: Wrap(
                                spacing: 10,
                                children: [
                                  FilledButton(
                                    onPressed: _load,
                                    child: const Text('Retry'),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: _openWebView,
                                    icon: const Icon(Icons.public, size: 18),
                                    label: const Text('Open in WebView'),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        )
                      : filtered.isEmpty
                          ? ListView(
                              padding: const EdgeInsets.all(32),
                              children: const [
                                Center(
                                  child: Text(
                                    'No manga found. Try another search or filter.',
                                  ),
                                ),
                              ],
                            )
                          : MangaCollectionView(
                              items: filtered,
                              layout: _layout,
                              controller: _scrollCtrl,
                              loadingMore: _loadingMore,
                              onTap: (item) {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => MangaDetailScreen(
                                      sourceId: item.sourceId,
                                      mangaId: item.id,
                                      initialTitle: item.title,
                                      initialCover: item.coverUrl,
                                      langs: _langs,
                                    ),
                                  ),
                                );
                              },
                            ),
            ),
          ),
        ],
      ),
    );
  }
}
