class SourceMatch {
  final String sourceId;
  final String sourceName;
  final String mangaId;
  final String? latestChapter;
  final double chapterNumber;

  const SourceMatch({
    required this.sourceId,
    required this.sourceName,
    required this.mangaId,
    this.latestChapter,
    required this.chapterNumber,
  });

  factory SourceMatch.fromJson(Map<String, dynamic> json) {
    return SourceMatch(
      sourceId: json['source_id'] as String? ?? '',
      sourceName: json['source_name'] as String? ?? '',
      mangaId: json['manga_id'] as String? ?? '',
      latestChapter: json['latest_chapter'] as String?,
      chapterNumber: (json['chapter_number'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class MangaSummary {
  final String id;
  final String sourceId;
  final String sourceName;
  final String title;
  final String coverUrl;
  final String? latestChapter;
  final double chapterNumber;
  final String mangaType;
  final String? status;
  final List<String> langs;
  final List<String> genres;
  final List<String> altTitles;
  final List<SourceMatch> alternatives;
  final DateTime? updatedAt;

  const MangaSummary({
    required this.id,
    required this.sourceId,
    required this.sourceName,
    required this.title,
    required this.coverUrl,
    this.latestChapter,
    required this.chapterNumber,
    required this.mangaType,
    this.status,
    required this.langs,
    this.genres = const [],
    this.altTitles = const [],
    this.alternatives = const [],
    this.updatedAt,
  });

  MangaSummary copyWith({
    String? latestChapter,
    double? chapterNumber,
    String? mangaType,
    List<String>? genres,
    DateTime? updatedAt,
  }) =>
      MangaSummary(
        id: id,
        sourceId: sourceId,
        sourceName: sourceName,
        title: title,
        coverUrl: coverUrl,
        latestChapter: latestChapter ?? this.latestChapter,
        chapterNumber: chapterNumber ?? this.chapterNumber,
        mangaType: mangaType ?? this.mangaType,
        status: status,
        langs: langs,
        genres: genres ?? this.genres,
        altTitles: altTitles,
        alternatives: alternatives,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  factory MangaSummary.fromJson(Map<String, dynamic> json) {
    final alts = (json['alternatives'] as List<dynamic>? ?? [])
        .map((e) => SourceMatch.fromJson(e as Map<String, dynamic>))
        .toList();
    return MangaSummary(
      id: json['id'] as String? ?? '',
      sourceId: json['source_id'] as String? ?? '',
      sourceName: json['source_name'] as String? ?? '',
      title: json['title'] as String? ?? 'Untitled',
      coverUrl: json['cover_url'] as String? ?? '',
      latestChapter: json['latest_chapter'] as String?,
      chapterNumber: (json['chapter_number'] as num?)?.toDouble() ?? 0.0,
      mangaType: json['manga_type'] as String? ?? 'Unknown',
      status: json['status'] as String?,
      langs: (json['langs'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList(),
      alternatives: alts,
      updatedAt: json['updated_at'] != null
          ? DateTime.tryParse(json['updated_at'].toString())
          : null,
    );
  }
}

class ChapterSummary {
  final String id;
  final String number;
  final String? title;
  final String? releasedAt;
  final String? lang;

  const ChapterSummary({
    required this.id,
    required this.number,
    this.title,
    this.releasedAt,
    this.lang,
  });

  factory ChapterSummary.fromJson(Map<String, dynamic> json) {
    return ChapterSummary(
      id: json['id'] as String? ?? '',
      number: json['number'] as String? ?? '0',
      title: json['title'] as String?,
      releasedAt: json['released_at'] as String?,
      lang: json['lang'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'number': number,
        if (title != null) 'title': title,
        if (releasedAt != null) 'released_at': releasedAt,
        if (lang != null) 'lang': lang,
      };
}

class MangaDetail {
  final String id;
  final String sourceId;
  final String sourceName;
  final String title;
  final String coverUrl;
  final String mangaType;
  final String? status;
  final String? author;
  final String description;
  final List<String> genres;
  final List<ChapterSummary> chapters;

  const MangaDetail({
    required this.id,
    required this.sourceId,
    required this.sourceName,
    required this.title,
    required this.coverUrl,
    required this.mangaType,
    this.status,
    this.author,
    required this.description,
    required this.genres,
    required this.chapters,
  });

  factory MangaDetail.fromJson(Map<String, dynamic> json) {
    return MangaDetail(
      id: json['id'] as String? ?? '',
      sourceId: json['source_id'] as String? ?? '',
      sourceName: json['source_name'] as String? ?? '',
      title: json['title'] as String? ?? 'Untitled',
      coverUrl: json['cover_url'] as String? ?? '',
      mangaType: json['manga_type'] as String? ?? 'Unknown',
      status: json['status'] as String?,
      author: json['author'] as String?,
      description: json['description'] as String? ?? '',
      genres: (json['genres'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList(),
      chapters: (json['chapters'] as List<dynamic>? ?? [])
          .map((e) => ChapterSummary.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'source_id': sourceId,
        'source_name': sourceName,
        'title': title,
        'cover_url': coverUrl,
        'manga_type': mangaType,
        if (status != null) 'status': status,
        if (author != null) 'author': author,
        'description': description,
        'genres': genres,
        'chapters': chapters.map((c) => c.toJson()).toList(),
      };
}

class ChapterPages {
  final String chapterId;
  final String mangaId;
  final String sourceId;
  final String title;
  final List<String> pages;
  final String? prevChapterId;
  final String? nextChapterId;

  const ChapterPages({
    required this.chapterId,
    required this.mangaId,
    required this.sourceId,
    required this.title,
    required this.pages,
    this.prevChapterId,
    this.nextChapterId,
  });

  factory ChapterPages.fromJson(Map<String, dynamic> json) {
    return ChapterPages(
      chapterId: json['chapter_id'] as String? ?? '',
      mangaId: json['manga_id'] as String? ?? '',
      sourceId: json['source_id'] as String? ?? '',
      title: json['title'] as String? ?? 'Chapter',
      pages: (json['pages'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList(),
      prevChapterId: json['prev_chapter_id'] as String?,
      nextChapterId: json['next_chapter_id'] as String?,
    );
  }
}

class SourceStatusInfo {
  final String id;
  final String name;
  final String baseUrl;
  final List<String> langs;
  final String description;
  final bool enabled;
  final String? pausedReason;

  const SourceStatusInfo({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.langs,
    required this.description,
    required this.enabled,
    this.pausedReason,
  });

  factory SourceStatusInfo.fromJson(Map<String, dynamic> json) {
    return SourceStatusInfo(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      baseUrl: json['base_url'] as String? ?? '',
      langs: (json['langs'] as List<dynamic>? ?? [])
          .map((e) => e.toString())
          .toList(),
      description: json['description'] as String? ?? '',
      enabled: json['enabled'] as bool? ?? true,
      pausedReason: json['paused_reason'] as String?,
    );
  }
}

class BookmarkItem {
  final String mangaId;
  final String sourceId;
  final String sourceName;
  final String title;
  final String coverUrl;
  final String? lastKnownChapter;
  final double lastChapterNumber;
  final int updatedAt;

  const BookmarkItem({
    required this.mangaId,
    required this.sourceId,
    required this.sourceName,
    required this.title,
    required this.coverUrl,
    this.lastKnownChapter,
    required this.lastChapterNumber,
    required this.updatedAt,
  });

  Map<String, dynamic> toMap() => {
        'manga_id': mangaId,
        'source_id': sourceId,
        'source_name': sourceName,
        'title': title,
        'cover_url': coverUrl,
        'last_known_chapter': lastKnownChapter,
        'last_chapter_number': lastChapterNumber,
        'updated_at': updatedAt,
      };

  factory BookmarkItem.fromMap(Map<String, dynamic> map) {
    return BookmarkItem(
      mangaId: map['manga_id'] as String,
      sourceId: map['source_id'] as String,
      sourceName: map['source_name'] as String,
      title: map['title'] as String,
      coverUrl: map['cover_url'] as String? ?? '',
      lastKnownChapter: map['last_known_chapter'] as String?,
      lastChapterNumber: (map['last_chapter_number'] as num?)?.toDouble() ?? 0.0,
      updatedAt: map['updated_at'] as int? ?? 0,
    );
  }
}

class HistoryItem {
  final String mangaId;
  final String sourceId;
  final String sourceName;
  final String title;
  final String coverUrl;
  final String chapterId;
  final String chapterNumber;
  final int readAt;

  const HistoryItem({
    required this.mangaId,
    required this.sourceId,
    required this.sourceName,
    required this.title,
    required this.coverUrl,
    required this.chapterId,
    required this.chapterNumber,
    required this.readAt,
  });

  Map<String, dynamic> toMap() => {
        'manga_id': mangaId,
        'source_id': sourceId,
        'source_name': sourceName,
        'title': title,
        'cover_url': coverUrl,
        'chapter_id': chapterId,
        'chapter_number': chapterNumber,
        'read_at': readAt,
      };

  factory HistoryItem.fromMap(Map<String, dynamic> map) {
    return HistoryItem(
      mangaId: map['manga_id'] as String,
      sourceId: map['source_id'] as String,
      sourceName: map['source_name'] as String,
      title: map['title'] as String,
      coverUrl: map['cover_url'] as String? ?? '',
      chapterId: map['chapter_id'] as String,
      chapterNumber: map['chapter_number'] as String,
      readAt: map['read_at'] as int? ?? 0,
    );
  }
}
