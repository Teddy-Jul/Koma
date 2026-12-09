import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../models/manga.dart';
import '../services/api_client.dart';
import '../services/local_db.dart';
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
  int _page = 1;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  bool _incognito = false;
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
    final saved = await LocalDb.instance.getSetting('langs', 'id,en');
    _langs = saved
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    _incognito = await LocalDb.instance.isSourceIncognito(widget.source.id);
    await _load();
  }

  Future<void> _toggleIncognito() async {
    final next = !_incognito;
    await LocalDb.instance.setSourceIncognito(widget.source.id, next);
    if (mounted) {
      setState(() => _incognito = next);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            next
                ? 'Incognito ON for ${widget.source.name} (no history or bookmarks saved)'
                : 'Incognito OFF for ${widget.source.name}',
          ),
        ),
      );
    }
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
    } catch (_) {
      if (mounted) {
        setState(() => _loadingMore = false);
      }
    }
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
            icon: Icon(
              _incognito
                  ? Icons.visibility_off
                  : Icons.visibility_off_outlined,
              color: _incognito ? Colors.purpleAccent : null,
            ),
            tooltip: _incognito ? 'Incognito ON' : 'Enable Incognito',
            onPressed: _toggleIncognito,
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
          if (_incognito)
            Container(
              width: double.infinity,
              color: Colors.purple.withValues(alpha: 0.25),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: const Row(
                children: [
                  Icon(Icons.visibility_off,
                      size: 16, color: Colors.purpleAccent),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Incognito ON: Bookmarks and history will not be saved for this source.',
                      style: TextStyle(fontSize: 12, color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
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
                          : Column(
                              children: [
                                Expanded(
                                  child: GridView.builder(
                                    controller: _scrollCtrl,
                                    padding: const EdgeInsets.all(12),
                                    gridDelegate:
                                        const SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: 2,
                                      childAspectRatio: 0.62,
                                      crossAxisSpacing: 10,
                                      mainAxisSpacing: 10,
                                    ),
                                    itemCount: filtered.length,
                                    itemBuilder: (context, idx) {
                                      final item = filtered[idx];
                                      final headers = ApiClient.instance
                                          .imageHeadersFor(item.sourceId);
                                      return GestureDetector(
                                        onTap: () {
                                          Navigator.of(context).push(
                                            MaterialPageRoute(
                                              builder: (_) =>
                                                  MangaDetailScreen(
                                                sourceId: item.sourceId,
                                                mangaId: item.id,
                                                initialTitle: item.title,
                                                initialCover: item.coverUrl,
                                                langs: _langs,
                                              ),
                                            ),
                                          );
                                        },
                                        child: Card(
                                          clipBehavior: Clip.antiAlias,
                                          shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(12),
                                          ),
                                          child: Stack(
                                            fit: StackFit.expand,
                                            children: [
                                              if (item.coverUrl.isNotEmpty)
                                                CachedNetworkImage(
                                                  imageUrl: item.coverUrl,
                                                  httpHeaders: headers,
                                                  fit: BoxFit.cover,
                                                  placeholder: (_, __) =>
                                                      Container(
                                                          color:
                                                              Colors.black26),
                                                  errorWidget: (_, __, ___) =>
                                                      const Center(
                                                          child: Icon(Icons
                                                              .broken_image)),
                                                )
                                              else
                                                Container(
                                                    color: Colors.black26),
                                              Positioned.fill(
                                                child: DecoratedBox(
                                                  decoration: BoxDecoration(
                                                    gradient: LinearGradient(
                                                      begin:
                                                          Alignment.topCenter,
                                                      end: Alignment
                                                          .bottomCenter,
                                                      colors: [
                                                        Colors.transparent,
                                                        Colors.black.withValues(
                                                            alpha: 0.85),
                                                      ],
                                                      stops: const [0.55, 1.0],
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              Positioned(
                                                left: 8,
                                                right: 8,
                                                bottom: 8,
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      item.title,
                                                      maxLines: 2,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        color: Colors.white,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        fontSize: 13,
                                                      ),
                                                    ),
                                                    const SizedBox(height: 2),
                                                    Text(
                                                      item.latestChapter ??
                                                          (item.mangaType !=
                                                                  'Unknown'
                                                              ? item.mangaType
                                                              : 'Tap to view'),
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        color: item.latestChapter !=
                                                                null
                                                            ? Colors
                                                                .amber.shade300
                                                            : Colors.white60,
                                                        fontSize: 11,
                                                        fontWeight:
                                                            FontWeight.w500,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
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
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2.2),
                                    ),
                                  ),
                              ],
                            ),
            ),
          ),
        ],
      ),
    );
  }
}
