import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../models/manga.dart';
import '../services/api_client.dart';

enum BrowseLayoutMode {
  grid,
  large,
  list;

  static BrowseLayoutMode fromString(String? raw) {
    return BrowseLayoutMode.values.firstWhere(
      (m) => m.name == raw,
      orElse: () => BrowseLayoutMode.grid,
    );
  }

  BrowseLayoutMode get next => switch (this) {
        BrowseLayoutMode.grid => BrowseLayoutMode.large,
        BrowseLayoutMode.large => BrowseLayoutMode.list,
        BrowseLayoutMode.list => BrowseLayoutMode.grid,
      };

  IconData get icon => switch (this) {
        BrowseLayoutMode.grid => Icons.grid_view,
        BrowseLayoutMode.large => Icons.view_agenda_outlined,
        BrowseLayoutMode.list => Icons.view_list,
      };

  String get label => switch (this) {
        BrowseLayoutMode.grid => 'Grid (2 Columns)',
        BrowseLayoutMode.large => 'Large Poster (1 Column)',
        BrowseLayoutMode.list => 'List View',
      };
}

class MangaCollectionView extends StatelessWidget {
  final List<MangaSummary> items;
  final BrowseLayoutMode layout;
  final ScrollController controller;
  final void Function(MangaSummary item) onTap;
  final bool showSourceBadges;
  final bool loadingMore;

  const MangaCollectionView({
    super.key,
    required this.items,
    required this.layout,
    required this.controller,
    required this.onTap,
    this.showSourceBadges = false,
    this.loadingMore = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: layout == BrowseLayoutMode.list
              ? ListView.separated(
                  controller: controller,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  itemCount: items.length,
                  separatorBuilder: (_, __) =>
                      const Divider(height: 1, indent: 74),
                  itemBuilder: (context, index) => _MangaListTile(
                    item: items[index],
                    showSource: showSourceBadges,
                    onTap: () => onTap(items[index]),
                  ),
                )
              : layout == BrowseLayoutMode.large
                  ? ListView.separated(
                      controller: controller,
                      padding: const EdgeInsets.all(12),
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 12),
                      itemBuilder: (context, index) => _MangaLargeCard(
                        item: items[index],
                        showSourceBadges: showSourceBadges,
                        onTap: () => onTap(items[index]),
                      ),
                    )
                  : GridView.builder(
                      controller: controller,
                      padding: const EdgeInsets.all(12),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2,
                        childAspectRatio: 0.62,
                        crossAxisSpacing: 10,
                        mainAxisSpacing: 12,
                      ),
                      itemCount: items.length,
                      itemBuilder: (context, index) => _MangaPosterCard(
                        item: items[index],
                        showSourceBadges: showSourceBadges,
                        onTap: () => onTap(items[index]),
                      ),
                    ),
        ),
        if (loadingMore)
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

String _subtitleFor(MangaSummary item) {
  return item.latestChapter ??
      (item.mangaType != 'Unknown' ? item.mangaType : 'Tap to view');
}

class _MangaLargeCard extends StatelessWidget {
  final MangaSummary item;
  final bool showSourceBadges;
  final VoidCallback onTap;

  const _MangaLargeCard({
    required this.item,
    required this.showSourceBadges,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final headers = ApiClient.instance.imageHeadersFor(item.sourceId);
    final subtitle = _subtitleFor(item);

    return GestureDetector(
      onTap: onTap,
      child: Card(
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Stack(
              children: [
                Container(
                  height: 190,
                  width: double.infinity,
                  color: Colors.black26,
                  child: item.coverUrl.isNotEmpty
                      ? CachedNetworkImage(
                          imageUrl: item.coverUrl,
                          httpHeaders: headers,
                          fit: BoxFit.contain,
                          placeholder: (_, __) =>
                              Container(color: Colors.black26),
                          errorWidget: (_, __, ___) => const Center(
                            child: Icon(Icons.broken_image, size: 32),
                          ),
                        )
                      : const Center(child: Icon(Icons.menu_book, size: 44)),
                ),
                if (showSourceBadges)
                  Positioned(
                    top: 8,
                    left: 8,
                    right: 8,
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
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: item.latestChapter != null
                          ? Colors.amber.shade300
                          : Colors.white60,
                      fontSize: 12,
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

class _MangaPosterCard extends StatelessWidget {
  final MangaSummary item;
  final bool showSourceBadges;
  final VoidCallback onTap;

  const _MangaPosterCard({
    required this.item,
    required this.showSourceBadges,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final headers = ApiClient.instance.imageHeadersFor(item.sourceId);
    final subtitle = _subtitleFor(item);

    return GestureDetector(
      onTap: onTap,
      child: Card(
        clipBehavior: Clip.antiAlias,
        color: Colors.black26,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (item.coverUrl.isNotEmpty)
              Container(
                color: Colors.black54,
                child: CachedNetworkImage(
                  imageUrl: item.coverUrl,
                  httpHeaders: headers,
                  fit: BoxFit.contain,
                  placeholder: (_, __) => Container(color: Colors.black26),
                  errorWidget: (_, __, ___) => const Center(
                    child: Icon(Icons.broken_image, size: 32),
                  ),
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
                      Colors.black.withValues(alpha: 0.88),
                    ],
                    stops: const [0.55, 1.0],
                  ),
                ),
              ),
            ),
            if (showSourceBadges)
              Positioned(
                top: 8,
                left: 8,
                right: 8,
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
                    subtitle,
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

class _MangaListTile extends StatelessWidget {
  final MangaSummary item;
  final bool showSource;
  final VoidCallback onTap;

  const _MangaListTile({
    required this.item,
    required this.showSource,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final headers = ApiClient.instance.imageHeadersFor(item.sourceId);
    final chapterText = _subtitleFor(item);
    final metaParts = <String>[
      if (showSource) item.sourceName,
      chapterText,
      if (showSource && item.alternatives.length > 1)
        '+${item.alternatives.length - 1} sites',
    ];

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          width: 48,
          height: 68,
          child: item.coverUrl.isNotEmpty
              ? CachedNetworkImage(
                  imageUrl: item.coverUrl,
                  httpHeaders: headers,
                  fit: BoxFit.cover,
                  placeholder: (_, __) => Container(color: Colors.black26),
                  errorWidget: (_, __, ___) =>
                      const Icon(Icons.broken_image, size: 22),
                )
              : Container(
                  color: Colors.black26,
                  child: const Icon(Icons.menu_book, size: 22),
                ),
        ),
      ),
      title: Text(
        item.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          metaParts.join(' • '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            color: item.latestChapter != null
                ? Colors.amber.shade300
                : Colors.white60,
          ),
        ),
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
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
