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

/// Parse ISO-8601 strings, epoch seconds/millis, common date strings, and
/// EN/ID relative timestamps (e.g. "37 menit lalu", "2h ago", "Yesterday").
DateTime? parseUpdatedAt(dynamic raw, {DateTime? now}) {
  if (raw == null) return null;
  if (raw is DateTime) return raw;
  if (raw is int) {
    if (raw <= 0) return null;
    // Heuristic: < 1e11 is epoch seconds, otherwise milliseconds.
    return DateTime.fromMillisecondsSinceEpoch(
      raw < 100000000000 ? raw * 1000 : raw,
      isUtc: true,
    ).toLocal();
  }
  final s = raw.toString().trim();
  if (s.isEmpty) return null;

  final pureInt = int.tryParse(s);
  if (pureInt != null) {
    return parseUpdatedAt(pureInt, now: now);
  }

  final iso = DateTime.tryParse(s);
  if (iso != null) return iso.toLocal();

  final ref = now ?? DateTime.now();
  final lower = s.toLowerCase();

  if (lower == 'just now' || lower == 'baru saja') return ref;
  if (lower == 'yesterday' || lower == 'kemarin') {
    return ref.subtract(const Duration(days: 1));
  }

  final relMatch = RegExp(
    r'(\d+)\s*(detik|second|sec|s|menit|minute|min|m|jam|hour|hr|h|hari|day|d|minggu|week|wk|w|bulan|month|mo|tahun|year|yr|y)\w*(?:\s+(?:yang\s+lalu|lalu|ago))?',
    caseSensitive: false,
  ).firstMatch(lower);
  if (relMatch != null) {
    final amount = int.tryParse(relMatch.group(1)!) ?? 0;
    final unit = relMatch.group(2)!;
    if (amount >= 0) {
      if (unit == 's' || unit.startsWith('sec') || unit == 'detik') {
        return ref.subtract(Duration(seconds: amount));
      }
      if (unit == 'm' || unit.startsWith('min') || unit == 'menit') {
        return ref.subtract(Duration(minutes: amount));
      }
      if (unit == 'h' || unit == 'hr' || unit.startsWith('hour') || unit == 'jam') {
        return ref.subtract(Duration(hours: amount));
      }
      if (unit == 'd' || unit.startsWith('day') || unit == 'hari') {
        return ref.subtract(Duration(days: amount));
      }
      if (unit == 'w' || unit == 'wk' || unit.startsWith('week') || unit == 'minggu') {
        return ref.subtract(Duration(days: amount * 7));
      }
      if (unit == 'mo' || unit.startsWith('month') || unit == 'bulan') {
        return ref.subtract(Duration(days: amount * 30));
      }
      if (unit == 'y' || unit == 'yr' || unit.startsWith('year') || unit == 'tahun') {
        return ref.subtract(Duration(days: amount * 365));
      }
    }
  }

  final slashDate = RegExp(r'^(\d{1,2})[/-](\d{1,2})[/-](\d{4})$').firstMatch(s);
  if (slashDate != null) {
    final a = int.parse(slashDate.group(1)!);
    final b = int.parse(slashDate.group(2)!);
    final year = int.parse(slashDate.group(3)!);
    final day = a > 12 ? a : b;
    final month = a > 12 ? b : a;
    if (month >= 1 && month <= 12 && day >= 1 && day <= 31) {
      return DateTime(year, month, day);
    }
  }

  const monthMap = <String, int>{
    'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'mei': 5,
    'jun': 6, 'jul': 7, 'aug': 8, 'agu': 8, 'sep': 9, 'oct': 10,
    'okt': 10, 'nov': 11, 'dec': 12, 'des': 12,
  };
  final namedDate = RegExp(
    r'(\d{1,2})\s+([a-z]{3,})\s+(\d{4})|([a-z]{3,})\s+(\d{1,2}),?\s+(\d{4})',
    caseSensitive: false,
  ).firstMatch(lower);
  if (namedDate != null) {
    final isDayFirst = namedDate.group(1) != null;
    final day = int.parse((isDayFirst ? namedDate.group(1) : namedDate.group(5))!);
    final mStr = (isDayFirst ? namedDate.group(2) : namedDate.group(4))!;
    final year = int.parse((isDayFirst ? namedDate.group(3) : namedDate.group(6))!);
    final month = monthMap[mStr.substring(0, 3)];
    if (month != null && day >= 1 && day <= 31) {
      return DateTime(year, month, day);
    }
  }

  return null;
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

    group.sort((a, b) {
      final chCmp = b.chapterNumber.compareTo(a.chapterNumber);
      if (chCmp != 0) return chCmp;
      final at = a.updatedAt;
      final bt = b.updatedAt;
      if (at != null && bt != null) return bt.compareTo(at);
      if (bt != null) return 1;
      if (at != null) return -1;
      return 0;
    });
    final winner = group.first;
    DateTime? latestUpdatedAt;
    for (final item in group) {
      final t = item.updatedAt;
      if (t != null && (latestUpdatedAt == null || t.isAfter(latestUpdatedAt))) {
        latestUpdatedAt = t;
      }
    }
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
        updatedAt: winner.updatedAt ?? latestUpdatedAt,
      ),
    );
  }

  return merged;
}

/// Order combined Dashboard items by `updatedAt` descending (newest first),
/// while proportionally interleaving items that have no `updatedAt` so sites
/// without homepage timestamps are not buried at the bottom.
List<MangaSummary> orderByRecencyWithFallback(List<MangaSummary> items) {
  if (items.length <= 1) return items;
  final withDate = items.where((m) => m.updatedAt != null).toList()
    ..sort((a, b) => b.updatedAt!.compareTo(a.updatedAt!));
  if (withDate.isEmpty) return items;
  final withoutDate = items.where((m) => m.updatedAt == null).toList();
  if (withoutDate.isEmpty) return withDate;

  final total = withDate.length + withoutDate.length;
  final result = <MangaSummary>[];
  var wdIdx = 0;
  var ndIdx = 0;
  // Spread `withoutDate` evenly across `total` slots, keeping at least the
  // top few newest dated items uninterrupted.
  final step = total / withoutDate.length;
  var nextNoDatePos = step < 3.0 ? 3.0 : step;

  for (var pos = 0; pos < total; pos++) {
    if (ndIdx < withoutDate.length &&
        (wdIdx >= withDate.length || pos >= nextNoDatePos.round())) {
      result.add(withoutDate[ndIdx++]);
      nextNoDatePos += step;
    } else if (wdIdx < withDate.length) {
      result.add(withDate[wdIdx++]);
    }
  }
  return result;
}
