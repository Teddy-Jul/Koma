import '../models/manga.dart';

/// Normalize a manga title for cross-source matching.
/// Strips bracketed tags like `(Official)` or `[ID]`, punctuation, and extra spaces.
String normalizeTitle(String title) {
  final buf = StringBuffer();
  int parenDepth = 0;
  int bracketDepth = 0;

  for (final rune in title.runes) {
    final ch = String.fromCharCode(rune);
    if (ch == '(') {
      parenDepth++;
    } else if (ch == ')') {
      if (parenDepth > 0) parenDepth--;
    } else if (ch == '[') {
      bracketDepth++;
    } else if (ch == ']') {
      if (bracketDepth > 0) bracketDepth--;
    } else if (parenDepth == 0 && bracketDepth == 0) {
      if (RegExp(r'[a-zA-Z0-9]').hasMatch(ch)) {
        buf.write(ch.toLowerCase());
      } else {
        buf.write(' ');
      }
    }
  }

  return buf.toString().trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).join(' ');
}

/// Normalize a genre string so variants like "Romance" and "Romances" map to the same key.
String normalizeGenreKey(String raw) {
  var s = raw.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  if (s.length > 4 &&
      s.endsWith('s') &&
      !s.endsWith('ss') &&
      !s.endsWith('us') &&
      !s.endsWith('is')) {
    s = s.substring(0, s.length - 1);
  }
  return s;
}

/// Build a sorted list of distinct genres (key -> display label) from loaded manga.
Map<String, String> collectDistinctGenres(List<MangaSummary> items) {
  final map = <String, String>{};
  for (final item in items) {
    for (final raw in item.genres) {
      final cleaned = raw.trim();
      if (cleaned.isEmpty) continue;
      final key = normalizeGenreKey(cleaned);
      if (key.isEmpty) continue;
      final existing = map[key];
      // Prefer the shorter singular-looking label (e.g. "Romance" over "Romances")
      if (existing == null || cleaned.length < existing.length) {
        map[key] = cleaned;
      }
    }
  }
  final sortedKeys = map.keys.toList()..sort();
  return {for (final k in sortedKeys) k: map[k]!};
}

/// Extract numeric chapter value from strings like "Ch. 60.5", "Chapter 50", "120".
double parseChapterNumber(String? raw) {
  if (raw == null || raw.trim().isEmpty) return 0.0;
  final match = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(raw);
  if (match == null) return 0.0;
  return double.tryParse(match.group(1)!) ?? 0.0;
}

/// Merge manga results from multiple websites.
/// When duplicate titles appear across sources, the source with the highest
/// chapter number wins as the primary result, while other sources are attached
/// to `alternatives` so the user can still switch sources on the detail screen.
List<MangaSummary> mergeAndCompare(List<MangaSummary> items) {
  final groups = <String, List<MangaSummary>>{};
  final aliasToGroup = <String, String>{};
  final order = <String>[];

  for (final item in items) {
    final primaryKey = normalizeTitle(item.title);
    final candidateKeys = <String>[
      if (primaryKey.isNotEmpty) primaryKey,
      ...item.altTitles.map(normalizeTitle).where((k) => k.isNotEmpty),
    ];

    String? matchedGroupKey;
    for (final k in candidateKeys) {
      if (aliasToGroup.containsKey(k)) {
        matchedGroupKey = aliasToGroup[k];
        break;
      }
    }

    final groupKey = matchedGroupKey ??
        (primaryKey.isNotEmpty ? primaryKey : '${item.sourceId}:${item.id}');

    if (!groups.containsKey(groupKey)) {
      order.add(groupKey);
    }
    groups.putIfAbsent(groupKey, () => []).add(item);

    for (final k in candidateKeys) {
      aliasToGroup.putIfAbsent(k, () => groupKey);
    }
  }

  final merged = <MangaSummary>[];
  for (final key in order) {
    final group = groups[key];
    if (group == null || group.isEmpty) continue;

    group.sort((a, b) => b.chapterNumber.compareTo(a.chapterNumber));
    final winner = group.first;
    final alternatives = <SourceMatch>[];

    if (group.length > 1) {
      for (final item in group) {
        // Only list each website once in Compare Sources
        final dup = alternatives.any((m) => m.sourceId == item.sourceId);
        if (!dup) {
          alternatives.add(
            SourceMatch(
              sourceId: item.sourceId,
              sourceName: item.sourceName,
              mangaId: item.id,
              latestChapter: item.latestChapter,
              chapterNumber: item.chapterNumber,
            ),
          );
        }
      }
    }

    final mergedGenres = <String>{
      for (final item in group) ...item.genres,
    }.toList();

    merged.add(
      MangaSummary(
        id: winner.id,
        sourceId: winner.sourceId,
        sourceName: winner.sourceName,
        title: winner.title,
        coverUrl: winner.coverUrl,
        latestChapter: winner.latestChapter,
        chapterNumber: winner.chapterNumber,
        mangaType: winner.mangaType,
        status: winner.status,
        langs: winner.langs,
        genres: mergedGenres,
        altTitles: winner.altTitles,
        alternatives: alternatives,
      ),
    );
  }

  return merged;
}
