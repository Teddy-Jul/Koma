import 'package:flutter/material.dart';

import '../models/manga.dart';
import '../services/api_client.dart';
import '../services/local_db.dart';
import 'manga_detail_screen.dart';
import 'webview_screen.dart';

/// Tachiyomi-style Similar Series screen with grouped horizontal poster rows:
/// MangaBaka recommendations first, followed by one row per installed source.
class SimilarSeriesScreen extends StatefulWidget {
  final String title;
  final String sourceId;
  final List<String> genres;

  const SimilarSeriesScreen({
    super.key,
    required this.title,
    required this.sourceId,
    this.genres = const [],
  });

  @override
  State<SimilarSeriesScreen> createState() => _SimilarSeriesScreenState();
}

class _SimilarSeriesScreenState extends State<SimilarSeriesScreen> {
  List<SimilarSeriesItem> _mbRecs = [];
  Map<String, List<MangaSummary>> _bySource = {};
  bool _loadingMb = true;
  bool _loadingSources = true;

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  Future<void> _loadAll() async {
    final hideNsfw =
        (await LocalDb.instance.getSetting('hide_nsfw', 'false')) == 'true';
    final savedLangs = await LocalDb.instance.getSetting('langs', 'id,en');
    final langs = savedLangs
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    final mbFuture = ApiClient.instance
        .fetchSimilarSeries(
          title: widget.title,
          genres: widget.genres,
          hideNsfw: hideNsfw,
        )
        .then((recs) {
      if (mounted) {
        setState(() {
          _mbRecs = recs;
          _loadingMb = false;
        });
      }
    }).catchError((_) {
      if (mounted) setState(() => _loadingMb = false);
    });

    final srcFuture = ApiClient.instance
        .findSimilarInInstalledSources(
          title: widget.title,
          preferredSourceId: widget.sourceId,
          genres: widget.genres,
          langs: langs,
          hideNsfw: hideNsfw,
          deduplicateTitles: false,
        )
        .then((matches) {
      if (!mounted) return;
      final grouped = <String, List<MangaSummary>>{};
      for (final m in matches) {
        grouped.putIfAbsent(m.sourceName, () => []).add(m);
      }
      setState(() {
        _bySource = grouped;
        _loadingSources = false;
      });
    }).catchError((_) {
      if (mounted) setState(() => _loadingSources = false);
    });

    await Future.wait([mbFuture, srcFuture]);
  }

  Future<void> _openMbItem(SimilarSeriesItem sim) async {
    String norm(String s) =>
        s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final targetNorms = <String>{
      norm(sim.title),
      ...sim.altTitles.map(norm).where((n) => n.isNotEmpty),
    };
    MangaSummary? existing;
    for (final list in _bySource.values) {
      for (final m in list) {
        if (targetNorms.contains(norm(m.title)) ||
            m.altTitles.any((a) => targetNorms.contains(norm(a)))) {
          existing = m;
          break;
        }
      }
      if (existing != null) break;
    }
    if (existing != null) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => MangaDetailScreen(
            sourceId: existing!.sourceId,
            mangaId: existing.id,
            initialTitle: existing.title,
            initialCover: existing.coverUrl,
            alternatives: existing.alternatives,
          ),
        ),
      );
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => WebViewScreen(url: sim.canonicalUrl, title: sim.title),
      ),
    );
  }

  Widget _buildPosterCard({
    required String title,
    required String coverUrl,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      width: 108,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: coverUrl.isNotEmpty
                  ? Image.network(
                      coverUrl,
                      width: 108,
                      height: 142,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                        width: 108,
                        height: 142,
                        color: Colors.grey.shade800,
                        child: const Icon(Icons.menu_book),
                      ),
                    )
                  : Container(
                      width: 108,
                      height: 142,
                      color: Colors.grey.shade800,
                      child: const Icon(Icons.menu_book),
                    ),
            ),
            const SizedBox(height: 5),
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                height: 1.15,
              ),
            ),
            if (subtitle.isNotEmpty)
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  color: Colors.tealAccent.shade200,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSection({
    required String header,
    required int count,
    required Widget body,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  header,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Text(
                '$count',
                style: TextStyle(
                  fontSize: 13,
                  color: Colors.grey.shade400,
                ),
              ),
            ],
          ),
        ),
        body,
        const Divider(height: 20),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final sourceEntries = _bySource.entries.toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Similar to ${widget.title}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          _buildSection(
            header: 'MangaBaka',
            count: _mbRecs.length,
            body: _loadingMb
                ? const Padding(
                    padding: EdgeInsets.all(20),
                    child: Center(child: CircularProgressIndicator()),
                  )
                : _mbRecs.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        child: Text(
                          'No similar series found on MangaBaka.',
                          style: TextStyle(color: Colors.grey),
                        ),
                      )
                    : SizedBox(
                        height: 196,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          itemCount: _mbRecs.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 10),
                          itemBuilder: (ctx, i) {
                            final sim = _mbRecs[i];
                            return _buildPosterCard(
                              title: sim.title,
                              coverUrl: sim.coverUrl,
                              subtitle: sim.subtitle,
                              onTap: () => _openMbItem(sim),
                            );
                          },
                        ),
                      ),
          ),
          if (_loadingSources)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 10),
                  Text('Searching your installed sources...'),
                ],
              ),
            )
          else if (sourceEntries.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Text(
                'No matching recommendations found in your enabled sources.',
                style: TextStyle(color: Colors.grey),
              ),
            )
          else
            for (final entry in sourceEntries)
              _buildSection(
                header: entry.key,
                count: entry.value.length,
                body: SizedBox(
                  height: 196,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: entry.value.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 10),
                    itemBuilder: (ctx, i) {
                      final item = entry.value[i];
                      return _buildPosterCard(
                        title: item.title,
                        coverUrl: item.coverUrl,
                        subtitle: item.latestChapter ?? '',
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => MangaDetailScreen(
                              sourceId: item.sourceId,
                              mangaId: item.id,
                              initialTitle: item.title,
                              initialCover: item.coverUrl,
                              alternatives: item.alternatives,
                            ),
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
