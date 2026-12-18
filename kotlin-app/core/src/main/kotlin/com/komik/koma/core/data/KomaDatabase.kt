package com.komik.koma.core.data

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import com.komik.koma.core.model.BookmarkEntry
import com.komik.koma.core.model.HistoryEntry
import com.komik.koma.core.model.InstalledSource
import com.komik.koma.core.model.LogEntry

class KomaDatabase(context: Context) : SQLiteOpenHelper(context, "koma_native.db", null, 2) {

    init {
        AppLogger.attachDbWriter { level, tag, msg ->
            insertLog(level, tag, msg)
        }
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS extension_repos (
                url TEXT PRIMARY KEY,
                added_at INTEGER NOT NULL
            )
            """.trimIndent()
        )
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS installed_sources (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                base_url TEXT NOT NULL,
                langs TEXT NOT NULL,
                version TEXT NOT NULL,
                pkg TEXT NOT NULL,
                raw_source_id TEXT NOT NULL,
                icon_url TEXT,
                nsfw INTEGER NOT NULL DEFAULT 0,
                enabled INTEGER NOT NULL DEFAULT 1,
                incognito INTEGER NOT NULL DEFAULT 0
            )
            """.trimIndent()
        )
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS bookmarks (
                source_id TEXT NOT NULL,
                manga_url TEXT NOT NULL,
                source_name TEXT NOT NULL,
                title TEXT NOT NULL,
                cover_url TEXT NOT NULL,
                added_at INTEGER NOT NULL,
                PRIMARY KEY (source_id, manga_url)
            )
            """.trimIndent()
        )
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS history (
                source_id TEXT NOT NULL,
                manga_url TEXT NOT NULL,
                source_name TEXT NOT NULL,
                title TEXT NOT NULL,
                cover_url TEXT NOT NULL,
                chapter_url TEXT NOT NULL,
                chapter_name TEXT NOT NULL,
                read_at INTEGER NOT NULL,
                PRIMARY KEY (source_id, manga_url)
            )
            """.trimIndent()
        )
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS read_chapters (
                source_id TEXT NOT NULL,
                manga_url TEXT NOT NULL,
                chapter_url TEXT NOT NULL,
                read_at INTEGER NOT NULL,
                PRIMARY KEY (source_id, manga_url, chapter_url)
            )
            """.trimIndent()
        )
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS settings (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            )
            """.trimIndent()
        )
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS app_logs (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                level TEXT NOT NULL,
                tag TEXT NOT NULL,
                message TEXT NOT NULL,
                created_at INTEGER NOT NULL
            )
            """.trimIndent()
        )
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        if (oldVersion < 2) {
            try {
                db.execSQL("ALTER TABLE installed_sources ADD COLUMN incognito INTEGER NOT NULL DEFAULT 0")
            } catch (_: Throwable) {}
        }
    }

    // --- Repos ---
    fun getRepos(): List<String> {
        val out = mutableListOf<String>()
        readableDatabase.rawQuery("SELECT url FROM extension_repos ORDER BY added_at DESC", null).use { c ->
            while (c.moveToNext()) out.add(c.getString(0))
        }
        return out
    }

    fun addRepo(url: String) {
        val cv = ContentValues().apply {
            put("url", url)
            put("added_at", System.currentTimeMillis())
        }
        writableDatabase.insertWithOnConflict("extension_repos", null, cv, SQLiteDatabase.CONFLICT_REPLACE)
    }

    fun removeRepo(url: String) {
        writableDatabase.delete("extension_repos", "url = ?", arrayOf(url))
    }

    // --- Installed Sources ---
    fun getInstalledSources(): List<InstalledSource> {
        val out = mutableListOf<InstalledSource>()
        readableDatabase.rawQuery(
            "SELECT id, name, base_url, langs, version, pkg, raw_source_id, icon_url, nsfw, enabled, incognito FROM installed_sources ORDER BY name COLLATE NOCASE ASC",
            null,
        ).use { c ->
            while (c.moveToNext()) {
                out.add(
                    InstalledSource(
                        id = c.getString(0),
                        name = c.getString(1),
                        baseUrl = c.getString(2),
                        langs = c.getString(3).split(',').map { it.trim() }.filter { it.isNotEmpty() },
                        version = c.getString(4),
                        pkg = c.getString(5),
                        rawSourceId = c.getString(6),
                        iconUrl = c.getString(7),
                        nsfw = c.getInt(8) != 0,
                        enabled = c.getInt(9) != 0,
                        incognito = c.getInt(10) != 0,
                    )
                )
            }
        }
        return out
    }

    fun upsertSource(src: InstalledSource) {
        val cv = ContentValues().apply {
            put("id", src.id)
            put("name", src.name)
            put("base_url", src.baseUrl)
            put("langs", src.langs.joinToString(","))
            put("version", src.version)
            put("pkg", src.pkg)
            put("raw_source_id", src.rawSourceId)
            put("icon_url", src.iconUrl)
            put("nsfw", if (src.nsfw) 1 else 0)
            put("enabled", if (src.enabled) 1 else 0)
            put("incognito", if (src.incognito) 1 else 0)
        }
        writableDatabase.insertWithOnConflict("installed_sources", null, cv, SQLiteDatabase.CONFLICT_REPLACE)
    }

    fun removeSource(id: String) {
        writableDatabase.delete("installed_sources", "id = ?", arrayOf(id))
    }

    // --- Bookmarks ---
    fun isBookmarked(sourceId: String, mangaUrl: String): Boolean {
        readableDatabase.rawQuery(
            "SELECT 1 FROM bookmarks WHERE source_id = ? AND manga_url = ? LIMIT 1",
            arrayOf(sourceId, mangaUrl),
        ).use { return it.moveToFirst() }
    }

    fun toggleBookmark(entry: BookmarkEntry): Boolean {
        return if (isBookmarked(entry.sourceId, entry.mangaUrl)) {
            writableDatabase.delete(
                "bookmarks",
                "source_id = ? AND manga_url = ?",
                arrayOf(entry.sourceId, entry.mangaUrl),
            )
            false
        } else {
            val cv = ContentValues().apply {
                put("source_id", entry.sourceId)
                put("manga_url", entry.mangaUrl)
                put("source_name", entry.sourceName)
                put("title", entry.title)
                put("cover_url", entry.coverUrl)
                put("added_at", entry.addedAt)
            }
            writableDatabase.insertWithOnConflict("bookmarks", null, cv, SQLiteDatabase.CONFLICT_REPLACE)
            true
        }
    }

    fun getBookmarks(): List<BookmarkEntry> {
        val out = mutableListOf<BookmarkEntry>()
        readableDatabase.rawQuery(
            "SELECT source_id, source_name, manga_url, title, cover_url, added_at FROM bookmarks ORDER BY added_at DESC",
            null,
        ).use { c ->
            while (c.moveToNext()) {
                out.add(
                    BookmarkEntry(
                        sourceId = c.getString(0),
                        sourceName = c.getString(1),
                        mangaUrl = c.getString(2),
                        title = c.getString(3),
                        coverUrl = c.getString(4),
                        addedAt = c.getLong(5),
                    )
                )
            }
        }
        return out
    }

    // --- History & Read Chapters ---
    fun recordRead(
        sourceId: String,
        sourceName: String,
        mangaUrl: String,
        title: String,
        coverUrl: String,
        chapterUrl: String,
        chapterName: String,
    ) {
        val now = System.currentTimeMillis()
        val db = writableDatabase
        db.beginTransaction()
        try {
            val hcv = ContentValues().apply {
                put("source_id", sourceId)
                put("manga_url", mangaUrl)
                put("source_name", sourceName)
                put("title", title)
                put("cover_url", coverUrl)
                put("chapter_url", chapterUrl)
                put("chapter_name", chapterName)
                put("read_at", now)
            }
            db.insertWithOnConflict("history", null, hcv, SQLiteDatabase.CONFLICT_REPLACE)

            val rcv = ContentValues().apply {
                put("source_id", sourceId)
                put("manga_url", mangaUrl)
                put("chapter_url", chapterUrl)
                put("read_at", now)
            }
            db.insertWithOnConflict("read_chapters", null, rcv, SQLiteDatabase.CONFLICT_REPLACE)
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    fun getReadChapters(sourceId: String, mangaUrl: String): Set<String> {
        val out = mutableSetOf<String>()
        readableDatabase.rawQuery(
            "SELECT chapter_url FROM read_chapters WHERE source_id = ? AND manga_url = ?",
            arrayOf(sourceId, mangaUrl),
        ).use { c ->
            while (c.moveToNext()) out.add(c.getString(0))
        }
        return out
    }

    fun getHistory(): List<HistoryEntry> {
        val out = mutableListOf<HistoryEntry>()
        readableDatabase.rawQuery(
            "SELECT source_id, source_name, manga_url, title, cover_url, chapter_url, chapter_name, read_at FROM history ORDER BY read_at DESC",
            null,
        ).use { c ->
            while (c.moveToNext()) {
                out.add(
                    HistoryEntry(
                        sourceId = c.getString(0),
                        sourceName = c.getString(1),
                        mangaUrl = c.getString(2),
                        title = c.getString(3),
                        coverUrl = c.getString(4),
                        chapterUrl = c.getString(5),
                        chapterName = c.getString(6),
                        readAt = c.getLong(7),
                    )
                )
            }
        }
        return out
    }

    fun removeHistory(sourceId: String, mangaUrl: String) {
        val db = writableDatabase
        db.beginTransaction()
        try {
            db.delete("history", "source_id = ? AND manga_url = ?", arrayOf(sourceId, mangaUrl))
            db.delete("read_chapters", "source_id = ? AND manga_url = ?", arrayOf(sourceId, mangaUrl))
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    fun clearHistory() {
        val db = writableDatabase
        db.beginTransaction()
        try {
            db.delete("history", null, null)
            db.delete("read_chapters", null, null)
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    // --- Settings & Logs ---
    fun getSetting(key: String, default: String = ""): String {
        readableDatabase.rawQuery("SELECT value FROM settings WHERE key = ? LIMIT 1", arrayOf(key)).use { c ->
            return if (c.moveToFirst()) c.getString(0) else default
        }
    }

    fun setSetting(key: String, value: String) {
        val cv = ContentValues().apply {
            put("key", key)
            put("value", value)
        }
        writableDatabase.insertWithOnConflict("settings", null, cv, SQLiteDatabase.CONFLICT_REPLACE)
    }

    private fun insertLog(level: String, tag: String, message: String) {
        val cv = ContentValues().apply {
            put("level", level)
            put("tag", tag)
            put("message", message)
            put("created_at", System.currentTimeMillis())
        }
        writableDatabase.insert("app_logs", null, cv)
        writableDatabase.execSQL("DELETE FROM app_logs WHERE id NOT IN (SELECT id FROM app_logs ORDER BY id DESC LIMIT 300)")
    }

    fun getLogs(): List<LogEntry> {
        val out = mutableListOf<LogEntry>()
        readableDatabase.rawQuery("SELECT id, level, tag, message, created_at FROM app_logs ORDER BY id DESC LIMIT 300", null).use { c ->
            while (c.moveToNext()) {
                out.add(LogEntry(c.getLong(0), c.getString(1), c.getString(2), c.getString(3), c.getLong(4)))
            }
        }
        return out
    }

    fun clearLogs() {
        writableDatabase.delete("app_logs", null, null)
    }
}
