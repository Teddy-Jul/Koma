import 'package:flutter/material.dart';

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
  String? _error;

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
    if (mounted) {
      setState(() => _layout = BrowseLayoutMode.fromString(savedLayout));
    }
    final saved = await LocalDb.instance.getSetting('langs', 'id,en');
    _langs = saved
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    await _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
        _page = 1;
        _hasMore = true;
      });
    }
    try {
      final res = await ApiClient.instance.getMangaList(
        source: widget.source.id,
        query: _searchCtrl.text,
        langs: _langs,
        page: 1,
        compare: false,
      );
      if (mounted) {
        setState(() {
          _items = res.items;
          _error = res.warnings.isNotEmpty && res.items.isEmpty
              ? res.warnings.join('\n')
              : null;
          _loading = false;
          _hasMore = res.items.isNotEmpty;
        });
        _enrichMissingChapters(res.items, reset: true);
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
        .where((m) => m.latestChapter == null || m.latestChapter!.isEmpty)
        .take(12)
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
          if (detail.chapters.isNotEmpty) {
            final latest = detail.chapters.first;
            final num = double.tryParse(latest.number) ?? 0.0;
            final updated = item.copyWith(
              latestChapter: 'Chapter ${latest.number}',
              chapterNumber: num,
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
        } catch (_) {}
      }
    }

    Future.wait(List.generate(2, (_) => runWorker())).ignore();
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
      onChanged: () => setState(() {}),
    );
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
                    onSelected: (_) => setState(() => _filter.typeFilter = t),
                  ),
                );
              }).toList(),
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _load,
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
