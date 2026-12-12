import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../models/manga.dart';
import '../../services/api_client.dart';

class MangaDetailHeader extends StatelessWidget {
  const MangaDetailHeader({
    super.key,
    required this.detail,
    required this.coverUrl,
    required this.initialTitle,
    required this.activeSourceId,
    required this.activeMangaId,
    required this.alternatives,
    required this.altChapterCounts,
    required this.history,
    required this.onStartReading,
    required this.onSelectAlternative,
    required this.onOpenSimilar,
  });

  final MangaDetail detail;
  final String coverUrl;
  final String initialTitle;
  final String activeSourceId;
  final String activeMangaId;
  final List<SourceMatch> alternatives;
  final Map<String, int> altChapterCounts;
  final HistoryItem? history;
  final VoidCallback onStartReading;
  final void Function(SourceMatch alt) onSelectAlternative;
  final VoidCallback onOpenSimilar;

  @override
  Widget build(BuildContext context) {
    final headers = ApiClient.instance.imageHeadersFor(activeSourceId);
    final displayTitle = (detail.title.contains('title_no=') ||
            (detail.title.contains('/') && initialTitle.isNotEmpty))
        ? initialTitle
        : detail.title;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 110,
                height: 158,
                child: coverUrl.isNotEmpty
                    ? CachedNetworkImage(
                        imageUrl: coverUrl,
                        httpHeaders: headers,
                        fit: BoxFit.cover,
                        errorWidget: (_, __, ___) =>
                            const Icon(Icons.broken_image),
                      )
                    : Container(color: Colors.black26),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    displayTitle,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text('Source: ${detail.sourceName}'),
                  if (detail.author != null) Text('Author: ${detail.author}'),
                  if (detail.status != null) Text('Status: ${detail.status}'),
                  const SizedBox(height: 10),
                  if (detail.chapters.isNotEmpty)
                    FilledButton.icon(
                      onPressed: onStartReading,
                      icon: const Icon(Icons.play_arrow),
                      label: Text(
                        history != null
                            ? 'Continue Ch. ${history!.chapterNumber}'
                            : 'Start Reading',
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        if (alternatives.length > 1) ...[
          const SizedBox(height: 14),
          const Text(
            'Compare Sources (Switch Website)',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: alternatives.map((alt) {
              final selected = alt.sourceId == activeSourceId &&
                  alt.mangaId == activeMangaId;
              final count = altChapterCounts['${alt.sourceId}|${alt.mangaId}'];
              final chText = alt.latestChapter ?? '?';
              return ChoiceChip(
                label: Text(
                  count != null
                      ? '${alt.sourceName} ($chText • $count ch)'
                      : '${alt.sourceName} ($chText)',
                ),
                selected: selected,
                onSelected: (_) {
                  if (!selected) onSelectAlternative(alt);
                },
              );
            }).toList(),
          ),
        ],
        const SizedBox(height: 14),
        Text(detail.description, style: const TextStyle(height: 1.4)),
        if (detail.genres.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: detail.genres
                .take(12)
                .map((g) => Chip(
                      label: Text(g, style: const TextStyle(fontSize: 11)),
                      visualDensity: VisualDensity.compact,
                    ))
                .toList(),
          ),
        ],
        const SizedBox(height: 14),
        OutlinedButton.icon(
          onPressed: onOpenSimilar,
          icon: const Icon(Icons.auto_awesome, size: 18),
          label: const Text('Similar / Readers Also Like'),
        ),
      ],
    );
  }
}
