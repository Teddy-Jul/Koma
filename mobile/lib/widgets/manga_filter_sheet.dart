import 'package:flutter/material.dart';

import '../engine/compare.dart';
import '../models/manga.dart';

const Set<String> nsfwKeywords = {
  'nsfw',
  'adult',
  '18+',
  'mature',
  'smut',
  'hentai',
  'ecchi',
  'erotica',
  'gore',
  'doujinshi',
  'yaoi',
  'yuri',
  'boys love',
  'girls love',
  'sexual violence',
  'pornographic',
  'sensitive',
  'erotic',
  'uncensored',
  'borderline',
  'r18',
  'r-18',
};

bool isNsfwManga(MangaSummary item) {
  for (final g in item.genres) {
    final lower = g.trim().toLowerCase();
    if (nsfwKeywords.contains(lower)) return true;
  }
  final typeLower = item.mangaType.trim().toLowerCase();
  if (nsfwKeywords.contains(typeLower)) return true;
  if (item.title.contains('🔞')) return true;
  if (item.sourceName.toLowerCase().contains('nsfw') ||
      item.id.toLowerCase().contains('nsfw')) {
    return true;
  }
  return RegExp(
    r'(?:18\+|r-?18|\b(?:nsfw|hentai|doujinshi|smut|erotica|erotic|uncensored)\b)',
    caseSensitive: false,
  ).hasMatch(item.title);
}

/// Shared filter and sort state for manga lists (Dashboard and per-source browse).
class MangaFilterState {
  Set<String>? _includedGenres;
  Set<String>? _excludedGenres;
  Set<String>? _selectedSources;
  bool genreMatchAll;
  bool hideNsfw;
  RangeValues chapterRange;
  String typeFilter;
  String sortBy;

  MangaFilterState({
    Set<String>? includedGenres,
    Set<String>? excludedGenres,
    Set<String>? selectedSources,
    this.genreMatchAll = false,
    this.hideNsfw = false,
    this.chapterRange = const RangeValues(0, 1000),
    this.typeFilter = 'All',
    this.sortBy = 'Default',
  })  : _includedGenres = includedGenres ?? {},
        _excludedGenres = excludedGenres ?? {},
        _selectedSources = selectedSources ?? {};

  Set<String> get includedGenres => _includedGenres ??= {};
  Set<String> get excludedGenres => _excludedGenres ??= {};
  Set<String> get selectedSources => _selectedSources ??= {};

  bool get isActive =>
      typeFilter != 'All' ||
      sortBy != 'Default' ||
      hideNsfw ||
      chapterRange.start > 0 ||
      chapterRange.end < 1000 ||
      includedGenres.isNotEmpty ||
      excludedGenres.isNotEmpty ||
      selectedSources.isNotEmpty;

  void reset() {
    typeFilter = 'All';
    sortBy = 'Default';
    chapterRange = const RangeValues(0, 1000);
    includedGenres.clear();
    excludedGenres.clear();
    selectedSources.clear();
    genreMatchAll = false;
    hideNsfw = false;
  }

  MangaFilterState clone() => MangaFilterState(
        includedGenres: Set<String>.from(includedGenres),
        excludedGenres: Set<String>.from(excludedGenres),
        selectedSources: Set<String>.from(selectedSources),
        genreMatchAll: genreMatchAll,
        hideNsfw: hideNsfw,
        chapterRange: chapterRange,
        typeFilter: typeFilter,
        sortBy: sortBy,
      );

  void copyFrom(MangaFilterState other) {
    includedGenres
      ..clear()
      ..addAll(other.includedGenres);
    excludedGenres
      ..clear()
      ..addAll(other.excludedGenres);
    selectedSources
      ..clear()
      ..addAll(other.selectedSources);
    genreMatchAll = other.genreMatchAll;
    hideNsfw = other.hideNsfw;
    chapterRange = other.chapterRange;
    typeFilter = other.typeFilter;
    sortBy = other.sortBy;
  }

  bool hasSameSources(MangaFilterState other) =>
      selectedSources.length == other.selectedSources.length &&
      selectedSources.containsAll(other.selectedSources);
}

bool _isPageItem(MangaSummary m) {
  final latest = (m.latestChapter ?? '').toLowerCase();
  return m.mangaType.toLowerCase() == 'oneshot' ||
      latest.contains('page') ||
      latest.contains('oneshot') ||
      latest.contains('single issue');
}

bool _isMostlyPages(List<MangaSummary> items) {
  var pageCount = 0;
  var labeled = 0;
  for (final m in items) {
    final latest = (m.latestChapter ?? '').trim();
    if (latest.isEmpty && m.mangaType.toLowerCase() != 'oneshot') continue;
    labeled++;
    if (_isPageItem(m)) pageCount++;
  }
  return pageCount > 0 && pageCount * 2 >= labeled;
}

double _effectiveCount(MangaSummary m) {
  final pm = RegExp(r'(\d+)\s*pages?', caseSensitive: false)
      .firstMatch(m.latestChapter ?? '');
  if (pm != null) {
    final parsed = double.tryParse(pm.group(1) ?? '');
    if (parsed != null && parsed > 0) return parsed;
  }
  return m.chapterNumber;
}

/// Applies type, genre include/exclude, chapter/page range, and sorting to [items].
List<MangaSummary> applyMangaFilters(
  List<MangaSummary> items,
  MangaFilterState filter,
) {
  final targetType = filter.typeFilter.trim().toLowerCase();
  var visible = targetType == 'all'
      ? List<MangaSummary>.from(items)
      : items.where((m) {
          final mt = m.mangaType.trim().toLowerCase();
          if (mt == targetType) return true;
          if (mt == 'unknown' || mt.isEmpty) {
            return m.genres.any((g) {
              final lg = g.trim().toLowerCase();
              if (lg == targetType) return true;
              if (targetType == 'manhwa' && lg == 'webtoon') return true;
              return false;
            });
          }
          return false;
        }).toList();

  if (filter.hideNsfw) {
    visible = visible.where((m) => !isNsfwManga(m)).toList();
  }

  if (filter.excludedGenres.isNotEmpty) {
    visible = visible.where((m) {
      final itemKeys = m.genres.map(normalizeGenreKey).toSet();
      return !filter.excludedGenres.any(itemKeys.contains);
    }).toList();
  }

  if (filter.includedGenres.isNotEmpty) {
    visible = visible.where((m) {
      final itemKeys = m.genres.map(normalizeGenreKey).toSet();
      if (itemKeys.isEmpty) return false;
      if (filter.genreMatchAll) {
        return filter.includedGenres.every(itemKeys.contains);
      }
      return filter.includedGenres.any(itemKeys.contains);
    }).toList();
  }

  if (filter.chapterRange.start > 0 || filter.chapterRange.end < 1000) {
    visible = visible.where((m) {
      final count = _effectiveCount(m);
      if (count < filter.chapterRange.start) return false;
      if (filter.chapterRange.end < 1000 &&
          count > filter.chapterRange.end) {
        return false;
      }
      return true;
    }).toList();
  }

  if (filter.sortBy == 'Last Updated') {
    visible.sort((a, b) {
      final at = a.updatedAt;
      final bt = b.updatedAt;
      if (at != null && bt != null) {
        final cmp = bt.compareTo(at);
        if (cmp != 0) return cmp;
      } else if (bt != null) {
        return 1;
      } else if (at != null) {
        return -1;
      }
      final aHas =
          (a.latestChapter != null && a.latestChapter!.isNotEmpty) ? 1 : 0;
      final bHas =
          (b.latestChapter != null && b.latestChapter!.isNotEmpty) ? 1 : 0;
      if (bHas != aHas) return bHas.compareTo(aHas);
      return b.chapterNumber.compareTo(a.chapterNumber);
    });
  } else if (filter.sortBy == 'Most Chapters' || filter.sortBy == 'Most Pages') {
    visible.sort((a, b) => _effectiveCount(b).compareTo(_effectiveCount(a)));
  } else if (filter.sortBy == 'Most Popular') {
    visible.sort((a, b) {
      final bySites = b.alternatives.length.compareTo(a.alternatives.length);
      if (bySites != 0) return bySites;
      return b.chapterNumber.compareTo(a.chapterNumber);
    });
  } else if (filter.sortBy == 'A-Z') {
    visible.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  }

  return visible;
}

/// Opens the half-screen draggable filter sheet for any manga grid screen.
void showMangaFilterSheet({
  required BuildContext context,
  required List<MangaSummary> items,
  required MangaFilterState filter,
  required VoidCallback onChanged,
  List<SourceStatusInfo> availableSources = const [],
  VoidCallback? onSourcesChanged,
  bool showGenres = true,
  List<String>? sortOptions,
}) {
  String genreQuery = '';
  final sheetCtrl = DraggableScrollableController();
  final websitesScrollCtrl = ScrollController();
  final genresScrollCtrl = ScrollController();
  final draft = filter.clone();

  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: DraggableScrollableSheet(
        controller: sheetCtrl,
        initialChildSize: 0.55,
        minChildSize: 0.35,
        maxChildSize: 0.92,
        expand: false,
        builder: (ctx, sheetScrollCtrl) => StatefulBuilder(
          builder: (ctx, setModalState) {
            final cs = Theme.of(ctx).colorScheme;
            final scopedItems = draft.selectedSources.isEmpty
                ? items
                : items.where((m) =>
                    draft.selectedSources.contains(m.sourceId) ||
                    m.alternatives
                        .any((a) => draft.selectedSources.contains(a.sourceId)))
                    .toList();
            final distinctGenres = collectDistinctGenres(
              scopedItems.isNotEmpty ? scopedItems : items,
            );
            final filteredGenres = distinctGenres.entries.where((e) {
              if (genreQuery.trim().isEmpty) return true;
              return e.value
                  .toLowerCase()
                  .contains(genreQuery.trim().toLowerCase());
            }).toList()
              ..sort((a, b) =>
                  a.value.toLowerCase().compareTo(b.value.toLowerCase()));
            final sortedSources = List<SourceStatusInfo>.from(availableSources)
              ..sort((a, b) =>
                  a.name.toLowerCase().compareTo(b.name.toLowerCase()));
            final boxDecoration = BoxDecoration(
              color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: cs.outlineVariant.withValues(alpha: 0.6),
              ),
            );

            return Column(
              children: [
                Expanded(
                  child: ListView(
                    controller: sheetScrollCtrl,
                    padding: const EdgeInsets.fromLTRB(18, 10, 18, 16),
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: Colors.grey.shade600,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Filters',
                            style: TextStyle(
                                fontSize: 18, fontWeight: FontWeight.bold),
                          ),
                          TextButton(
                            onPressed: () {
                              draft.reset();
                              setModalState(() {});
                            },
                            child: const Text('Reset'),
                          ),
                        ],
                      ),
                      if (sortedSources.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        const Text(
                          'Websites shown in Dashboard',
                          style: TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 13),
                        ),
                        const SizedBox(height: 6),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: boxDecoration,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 142),
                            child: Scrollbar(
                              controller: websitesScrollCtrl,
                              thumbVisibility: true,
                              child: SingleChildScrollView(
                                controller: websitesScrollCtrl,
                                primary: false,
                                child: Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: [
                                    FilterChip(
                                      label: const Text('None'),
                                      selected: draft.selectedSources.isEmpty,
                                      onSelected: (_) {
                                        draft.selectedSources.clear();
                                        setModalState(() {});
                                      },
                                    ),
                                    ...sortedSources.map((src) {
                                      final selected = draft.selectedSources
                                          .contains(src.id);
                                      return FilterChip(
                                        label: Text(src.name),
                                        selected: selected,
                                        onSelected: (val) {
                                          if (val) {
                                            draft.selectedSources.add(src.id);
                                          } else {
                                            draft.selectedSources
                                                .remove(src.id);
                                          }
                                          setModalState(() {});
                                        },
                                      );
                                    }),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (showGenres) ...[
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Expanded(
                              child: Text(
                                'Genres / Tags / Themes (tap: include -> exclude -> off)',
                                style: TextStyle(
                                    fontWeight: FontWeight.w600, fontSize: 13),
                              ),
                            ),
                          SegmentedButton<bool>(
                            segments: const [
                              ButtonSegment(value: false, label: Text('OR')),
                              ButtonSegment(value: true, label: Text('AND')),
                            ],
                            selected: {draft.genreMatchAll},
                            onSelectionChanged: (val) {
                              draft.genreMatchAll = val.first;
                              setModalState(() {});
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        onTap: () {
                          if (sheetCtrl.isAttached) {
                            sheetCtrl.animateTo(
                              0.88,
                              duration: const Duration(milliseconds: 220),
                              curve: Curves.easeOut,
                            );
                          }
                        },
                        onChanged: (v) => setModalState(() => genreQuery = v),
                        decoration: InputDecoration(
                          hintText: 'Search genres, tags, themes...',
                          prefixIcon: const Icon(Icons.search, size: 18),
                          isDense: true,
                          filled: true,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide.none,
                          ),
                          contentPadding:
                              const EdgeInsets.symmetric(vertical: 8),
                        ),
                      ),
                      const SizedBox(height: 10),
                        if (distinctGenres.isEmpty)
                          const Text(
                            'No genres/tags loaded yet from current items.',
                            style: TextStyle(fontSize: 12, color: Colors.grey),
                          )
                        else if (filteredGenres.isEmpty)
                          const Text(
                            'No matching genres or tags.',
                            style: TextStyle(fontSize: 12, color: Colors.grey),
                          )
                        else
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(10),
                            decoration: boxDecoration,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 142),
                              child: Scrollbar(
                                controller: genresScrollCtrl,
                                thumbVisibility: true,
                                child: SingleChildScrollView(
                                  controller: genresScrollCtrl,
                                  primary: false,
                                  child: Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    children: filteredGenres.map((entry) {
                                      final key = entry.key;
                                      final isIncluded =
                                          draft.includedGenres.contains(key);
                                      final isExcluded =
                                          draft.excludedGenres.contains(key);

                                      Color? bg;
                                      Color border = cs.outline;
                                      IconData? icon;
                                      if (isIncluded) {
                                        bg = Colors.green.withValues(alpha: 0.25);
                                        border = Colors.greenAccent.shade400;
                                        icon = Icons.check;
                                      } else if (isExcluded) {
                                        bg = Colors.red.withValues(alpha: 0.25);
                                        border = Colors.redAccent.shade200;
                                        icon = Icons.close;
                                      }

                                      return InkWell(
                                        borderRadius: BorderRadius.circular(16),
                                        onTap: () {
                                          if (!isIncluded && !isExcluded) {
                                            draft.includedGenres.add(key);
                                          } else if (isIncluded) {
                                            draft.includedGenres.remove(key);
                                            draft.excludedGenres.add(key);
                                          } else {
                                            draft.excludedGenres.remove(key);
                                          }
                                          setModalState(() {});
                                        },
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 10, vertical: 6),
                                          decoration: BoxDecoration(
                                            color: bg ?? cs.surfaceContainerLow,
                                            borderRadius:
                                                BorderRadius.circular(16),
                                            border: Border.all(color: border),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              if (icon != null) ...[
                                                Icon(icon,
                                                    size: 14, color: border),
                                                const SizedBox(width: 4),
                                              ],
                                              Text(
                                                entry.value,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color:
                                                      (isIncluded || isExcluded)
                                                          ? border
                                                          : cs.onSurface,
                                                  fontWeight:
                                                      (isIncluded || isExcluded)
                                                          ? FontWeight.w600
                                                          : FontWeight.normal,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      );
                                    }).toList(),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                      const SizedBox(height: 14),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            _isMostlyPages(scopedItems)
                                ? 'Pages (Min - Max)'
                                : 'Chapters (Min - Max)',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          Text(
                            '${draft.chapterRange.start.round()} - ${draft.chapterRange.end >= 1000 ? '1000+' : draft.chapterRange.end.round()}',
                            style: const TextStyle(
                                fontSize: 12, color: Colors.tealAccent),
                          ),
                        ],
                      ),
                      RangeSlider(
                        values: draft.chapterRange,
                        min: 0,
                        max: 1000,
                        divisions: 20,
                        labels: RangeLabels(
                          '${draft.chapterRange.start.round()}',
                          draft.chapterRange.end >= 1000
                              ? '1000+'
                              : '${draft.chapterRange.end.round()}',
                        ),
                        onChanged: (values) {
                          draft.chapterRange = values;
                          setModalState(() {});
                        },
                      ),
                      const SizedBox(height: 10),
                      const Text('Type',
                          style: TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        children: ['All', 'Manga', 'Manhwa', 'Manhua'].map((t) {
                          return ChoiceChip(
                            label: Text(t),
                            selected: draft.typeFilter == t,
                            onSelected: (_) {
                              draft.typeFilter = t;
                              setModalState(() {});
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 14),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Hide NSFW / 18+',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: const Text(
                          'Filter out adult, ecchi, smut, and 18+ titles',
                          style: TextStyle(fontSize: 12),
                        ),
                        value: draft.hideNsfw,
                        onChanged: (v) {
                          draft.hideNsfw = v;
                          setModalState(() {});
                        },
                      ),
                      const SizedBox(height: 6),
                      const Text('Sort By',
                          style: TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      Builder(
                        builder: (context) {
                          final mostlyPages = _isMostlyPages(scopedItems);
                          final rawSorts = sortOptions ??
                              <String>[
                                'Default',
                                if (scopedItems.any((m) =>
                                    m.latestChapter != null &&
                                    m.latestChapter!.isNotEmpty))
                                  'Last Updated',
                                if (scopedItems.any((m) => _effectiveCount(m) > 0))
                                  mostlyPages ? 'Most Pages' : 'Most Chapters',
                                if (availableSources.length > 1 ||
                                    scopedItems
                                        .any((m) => m.alternatives.isNotEmpty))
                                  'Most Popular',
                              ];
                          final effectiveSorts = rawSorts
                              .map((s) => (mostlyPages && s == 'Most Chapters')
                                  ? 'Most Pages'
                                  : (!mostlyPages && s == 'Most Pages')
                                      ? 'Most Chapters'
                                      : s)
                              .toList();
                          if (!effectiveSorts.contains(draft.sortBy)) {
                            draft.sortBy = effectiveSorts.first;
                          }
                          return Wrap(
                            spacing: 8,
                            children: effectiveSorts.map((s) {
                              return ChoiceChip(
                                label: Text(s),
                                selected: draft.sortBy == s,
                                onSelected: (_) {
                                  draft.sortBy = s;
                                  setModalState(() {});
                                },
                              );
                            }).toList(),
                          );
                        },
                      ),
                    ],
                  ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: () {
                          final sourcesChanged =
                              !filter.hasSameSources(draft);
                          filter.copyFrom(draft);
                          Navigator.of(ctx).pop();
                          onChanged();
                          if (sourcesChanged) {
                            onSourcesChanged?.call();
                          }
                        },
                        child: const Text('Apply Filters'),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}
