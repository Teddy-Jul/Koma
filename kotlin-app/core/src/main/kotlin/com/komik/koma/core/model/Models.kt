package com.komik.koma.core.model

data class InstalledSource(
    val id: String,
    val name: String,
    val baseUrl: String,
    val langs: List<String>,
    val version: String,
    val pkg: String,
    val rawSourceId: String,
    val iconUrl: String?,
    val nsfw: Boolean,
    val enabled: Boolean = true,
    val incognito: Boolean = false,
)

data class RepoExtensionEntry(
    val id: String,
    val rawSourceId: String,
    val name: String,
    val pkg: String,
    val baseUrl: String,
    val langs: List<String>,
    val version: String,
    val iconUrl: String?,
    val apkUrl: String?,
    val nsfw: Boolean,
)

data class MangaCard(
    val sourceId: String,
    val sourceName: String,
    val url: String,
    val title: String,
    val coverUrl: String,
    val genres: List<String> = emptyList(),
    val lang: String = "en",
)

data class ChapterItem(
    val url: String,
    val name: String,
    val number: Double,
    val dateUpload: Long,
    val scanlator: String? = null,
    val isRead: Boolean = false,
)

data class MangaDetailModel(
    val sourceId: String,
    val sourceName: String,
    val url: String,
    val title: String,
    val coverUrl: String,
    val author: String,
    val artist: String,
    val description: String,
    val genres: List<String>,
    val status: Int,
    val chapters: List<ChapterItem>,
)

data class HistoryEntry(
    val sourceId: String,
    val sourceName: String,
    val mangaUrl: String,
    val title: String,
    val coverUrl: String,
    val chapterUrl: String,
    val chapterName: String,
    val readAt: Long,
)

data class BookmarkEntry(
    val sourceId: String,
    val sourceName: String,
    val mangaUrl: String,
    val title: String,
    val coverUrl: String,
    val addedAt: Long,
)

data class LogEntry(
    val id: Long,
    val level: String,
    val tag: String,
    val message: String,
    val createdAt: Long,
)
