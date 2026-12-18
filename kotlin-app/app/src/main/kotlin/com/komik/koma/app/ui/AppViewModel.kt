package com.komik.koma.app.ui

import android.app.Application
import android.webkit.CookieManager
import android.webkit.WebStorage
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.komik.koma.app.KomaApp
import com.komik.koma.core.data.AppLogger
import com.komik.koma.core.ext.ExtensionRepoService
import com.komik.koma.core.model.BookmarkEntry
import com.komik.koma.core.model.HistoryEntry
import com.komik.koma.core.model.InstalledSource
import com.komik.koma.core.model.LogEntry
import com.komik.koma.core.model.MangaCard
import com.komik.koma.core.model.MangaDetailModel
import com.komik.koma.core.model.RepoExtensionEntry
import com.komik.koma.core.security.SecurityGuard
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class AppViewModel(application: Application) : AndroidViewModel(application) {
    private val app = application as KomaApp
    val db = app.db
    val extLoader = app.extLoader

    private val _repos = MutableStateFlow<List<String>>(emptyList())
    val repos: StateFlow<List<String>> = _repos.asStateFlow()

    private val _installedSources = MutableStateFlow<List<InstalledSource>>(emptyList())
    val installedSources: StateFlow<List<InstalledSource>> = _installedSources.asStateFlow()

    private val _repoExtensions = MutableStateFlow<List<RepoExtensionEntry>>(emptyList())
    val repoExtensions: StateFlow<List<RepoExtensionEntry>> = _repoExtensions.asStateFlow()

    private val _extLoading = MutableStateFlow(false)
    val extLoading: StateFlow<Boolean> = _extLoading.asStateFlow()

    private val _extError = MutableStateFlow<String?>(null)
    val extError: StateFlow<String?> = _extError.asStateFlow()

    private val _bookmarks = MutableStateFlow<List<BookmarkEntry>>(emptyList())
    val bookmarks: StateFlow<List<BookmarkEntry>> = _bookmarks.asStateFlow()

    private val _history = MutableStateFlow<List<HistoryEntry>>(emptyList())
    val history: StateFlow<List<HistoryEntry>> = _history.asStateFlow()

    private val _logs = MutableStateFlow<List<LogEntry>>(emptyList())
    val logs: StateFlow<List<LogEntry>> = _logs.asStateFlow()

    private val _selectedLangs = MutableStateFlow<Set<String>>(emptySet())
    val selectedLangs: StateFlow<Set<String>> = _selectedLangs.asStateFlow()

    private val _hideNsfw = MutableStateFlow(false)
    val hideNsfw: StateFlow<Boolean> = _hideNsfw.asStateFlow()

    init {
        refreshAllLocal()
    }

    fun refreshAllLocal() {
        viewModelScope.launch(Dispatchers.IO) {
            _repos.value = db.getRepos()
            _installedSources.value = db.getInstalledSources()
            _bookmarks.value = db.getBookmarks()
            _history.value = db.getHistory()
            _logs.value = db.getLogs()
            val rawLangs = db.getSetting("ext_filter_langs", "")
            _selectedLangs.value = rawLangs.split(',').map { it.trim().lowercase() }.filter { it.isNotEmpty() }.toSet()
            _hideNsfw.value = db.getSetting("hide_nsfw", "false") == "true"
        }
    }

    fun setSelectedLangs(langs: Set<String>) {
        _selectedLangs.value = langs
        viewModelScope.launch(Dispatchers.IO) {
            db.setSetting("ext_filter_langs", langs.sorted().joinToString(","))
        }
    }

    fun setHideNsfw(hide: Boolean) {
        _hideNsfw.value = hide
        viewModelScope.launch(Dispatchers.IO) {
            db.setSetting("hide_nsfw", if (hide) "true" else "false")
        }
    }

    fun addRepo(url: String, onDone: (String?) -> Unit) {
        viewModelScope.launch(Dispatchers.IO) {
            try {
                val clean = url.trim().trimEnd('/')
                val full = if (clean.contains("://")) clean else "https://$clean"
                SecurityGuard.validateExternalUrl(full)
                db.addRepo(full)
                _repos.value = db.getRepos()
                loadRepoExtensions()
                withContext(Dispatchers.Main) { onDone(null) }
            } catch (t: Throwable) {
                withContext(Dispatchers.Main) { onDone(t.message ?: "Invalid URL") }
            }
        }
    }

    fun removeRepo(url: String) {
        viewModelScope.launch(Dispatchers.IO) {
            db.removeRepo(url)
            _repos.value = db.getRepos()
            loadRepoExtensions()
        }
    }

    fun loadRepoExtensions() {
        viewModelScope.launch(Dispatchers.IO) {
            _extLoading.value = true
            _extError.value = null
            val all = mutableListOf<RepoExtensionEntry>()
            val seen = HashSet<String>()
            var firstErr: String? = null
            for (repo in db.getRepos()) {
                try {
                    val items = ExtensionRepoService.fetchIndex(extLoader.httpClient, repo)
                    for (item in items) {
                        if (seen.add(item.id)) all.add(item)
                    }
                } catch (t: Throwable) {
                    firstErr = firstErr ?: (t.message ?: "Failed to load repo")
                }
            }
            _repoExtensions.value = all
            if (all.isEmpty() && firstErr != null) _extError.value = firstErr
            _extLoading.value = false
        }
    }

    fun installExtension(entry: RepoExtensionEntry, onResult: (String?) -> Unit) {
        viewModelScope.launch(Dispatchers.IO) {
            try {
                val apkUrl = entry.apkUrl
                if (!apkUrl.isNullOrBlank() && entry.pkg.isNotBlank()) {
                    extLoader.downloadAndInstall(entry.pkg, apkUrl)
                } else {
                    throw IllegalStateException("Extension package URL missing")
                }
                db.upsertSource(
                    InstalledSource(
                        id = entry.id,
                        name = entry.name,
                        baseUrl = entry.baseUrl,
                        langs = entry.langs,
                        version = entry.version,
                        pkg = entry.pkg,
                        rawSourceId = entry.rawSourceId,
                        iconUrl = entry.iconUrl,
                        nsfw = entry.nsfw,
                    )
                )
                _installedSources.value = db.getInstalledSources()
                _logs.value = db.getLogs()
                withContext(Dispatchers.Main) { onResult(null) }
            } catch (t: Throwable) {
                AppLogger.error("SOURCES", "Install failed for ${entry.name}: ${t.message}")
                _logs.value = db.getLogs()
                withContext(Dispatchers.Main) { onResult(t.message ?: "Install failed") }
            }
        }
    }

    fun uninstallSource(src: InstalledSource) {
        viewModelScope.launch(Dispatchers.IO) {
            db.removeSource(src.id)
            val remaining = db.getInstalledSources()
            _installedSources.value = remaining
            if (src.pkg.isNotBlank() && remaining.none { it.pkg == src.pkg }) {
                extLoader.uninstall(src.pkg)
            }
            _logs.value = db.getLogs()
        }
    }

    fun updateSource(src: InstalledSource) {
        viewModelScope.launch(Dispatchers.IO) {
            db.upsertSource(src)
            _installedSources.value = db.getInstalledSources()
        }
    }

    fun addUrlSource(rawUrl: String, customName: String, onDone: (String?) -> Unit) {
        viewModelScope.launch(Dispatchers.IO) {
            try {
                val clean = rawUrl.trim().trimEnd('/')
                val full = if (clean.contains("://")) clean else "https://$clean"
                val uri = SecurityGuard.validateExternalUrl(full)
                val host = uri.host ?: "source"
                val id = "url_${host.replace(Regex("[^a-zA-Z0-9]+"), "_")}"
                val title = customName.trim().ifEmpty { host.removePrefix("www.") }
                db.upsertSource(
                    InstalledSource(
                        id = id,
                        name = title,
                        baseUrl = uri.toString().trimEnd('/'),
                        langs = listOf("en"),
                        version = "1.0",
                        pkg = "",
                        rawSourceId = "",
                        iconUrl = null,
                        nsfw = false,
                    )
                )
                _installedSources.value = db.getInstalledSources()
                withContext(Dispatchers.Main) { onDone(null) }
            } catch (t: Throwable) {
                withContext(Dispatchers.Main) { onDone(t.message ?: "Invalid URL") }
            }
        }
    }

    suspend fun fetchFeed(src: InstalledSource, page: Int, popular: Boolean, query: String? = null): List<MangaCard> =
        withContext(Dispatchers.IO) {
            try {
                val res = extLoader.getFeed(src, page, popular, query)
                AppLogger.info("FETCH", "${src.name} page=$page popular=$popular -> ${res.size} items")
                res
            } catch (t: Throwable) {
                if (t is kotlin.coroutines.cancellation.CancellationException) throw t
                android.util.Log.e("Koma/Fetch", "fetchFeed failed for ${src.name} (${src.pkg})", t)
                AppLogger.error("FETCH", "${src.name}: ${t::class.java.simpleName}: ${t.message}")
                throw t
            }
        }

    suspend fun fetchDetails(src: InstalledSource, mangaUrl: String): MangaDetailModel =
        withContext(Dispatchers.IO) {
            try {
                val readSet = db.getReadChapters(src.id, mangaUrl)
                extLoader.getDetails(src, mangaUrl, readSet)
            } catch (t: Throwable) {
                if (t is kotlin.coroutines.cancellation.CancellationException) throw t
                android.util.Log.e("Koma/Fetch", "fetchDetails failed for ${src.name} (${src.pkg}) url=$mangaUrl", t)
                AppLogger.error("FETCH", "${src.name} details: ${t::class.java.simpleName}: ${t.message}")
                throw t
            }
        }

    suspend fun fetchPages(src: InstalledSource, chapterUrl: String): List<String> =
        withContext(Dispatchers.IO) {
            try {
                extLoader.getPages(src, chapterUrl)
            } catch (t: Throwable) {
                if (t is kotlin.coroutines.cancellation.CancellationException) throw t
                android.util.Log.e("Koma/Fetch", "fetchPages failed for ${src.name} (${src.pkg}) url=$chapterUrl", t)
                AppLogger.error("FETCH", "${src.name} pages: ${t::class.java.simpleName}: ${t.message}")
                throw t
            }
        }

    fun toggleBookmark(detail: MangaDetailModel): Boolean {
        val bookmarked = db.toggleBookmark(
            BookmarkEntry(
                sourceId = detail.sourceId,
                sourceName = detail.sourceName,
                mangaUrl = detail.url,
                title = detail.title,
                coverUrl = detail.coverUrl,
                addedAt = System.currentTimeMillis(),
            )
        )
        _bookmarks.value = db.getBookmarks()
        return bookmarked
    }

    fun recordChapterRead(source: InstalledSource, detail: MangaDetailModel, chapterUrl: String, chapterName: String) {
        if (source.incognito) return
        viewModelScope.launch(Dispatchers.IO) {
            db.recordRead(
                sourceId = detail.sourceId,
                sourceName = detail.sourceName,
                mangaUrl = detail.url,
                title = detail.title,
                coverUrl = detail.coverUrl,
                chapterUrl = chapterUrl,
                chapterName = chapterName,
            )
            _history.value = db.getHistory()
        }
    }

    fun removeHistory(sourceId: String, mangaUrl: String) {
        viewModelScope.launch(Dispatchers.IO) {
            db.removeHistory(sourceId, mangaUrl)
            _history.value = db.getHistory()
        }
    }

    fun clearHistory() {
        viewModelScope.launch(Dispatchers.IO) {
            db.clearHistory()
            _history.value = db.getHistory()
        }
    }

    fun clearWebCookiesAndCache() {
        CookieManager.getInstance().removeAllCookies(null)
        CookieManager.getInstance().flush()
        WebStorage.getInstance().deleteAllData()
        app.cacheDir.deleteRecursively()
        AppLogger.info("PRIVACY", "Cleared cookies and cache")
        refreshAllLocal()
    }

    fun clearLogs() {
        viewModelScope.launch(Dispatchers.IO) {
            db.clearLogs()
            AppLogger.clear()
            _logs.value = emptyList()
        }
    }
}
