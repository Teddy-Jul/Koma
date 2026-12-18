package com.komik.koma.core.ext

import android.app.Application
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import com.komik.koma.core.data.AppLogger
import com.komik.koma.core.model.ChapterItem
import com.komik.koma.core.model.InstalledSource
import com.komik.koma.core.model.MangaCard
import com.komik.koma.core.model.MangaDetailModel
import com.komik.koma.core.security.SecurityGuard
import dalvik.system.DexClassLoader
import eu.kanade.tachiyomi.network.NetworkHelper
import eu.kanade.tachiyomi.source.CatalogueSource
import eu.kanade.tachiyomi.source.SourceFactory
import eu.kanade.tachiyomi.source.model.FilterList
import eu.kanade.tachiyomi.source.model.SChapter
import eu.kanade.tachiyomi.source.model.SManga
import eu.kanade.tachiyomi.source.online.HttpSource
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
import okhttp3.Request
import uy.kohesive.injekt.Injekt
import java.io.File
import java.util.concurrent.ConcurrentHashMap

class ExtensionLoader(private val context: Context) {
    private val extDir = File(context.filesDir, "extensions").apply { mkdirs() }
    private val loaded = ConcurrentHashMap<String, List<CatalogueSource>>()
    private val mangaCache = ConcurrentHashMap<String, SManga>()
    private val chapterCache = ConcurrentHashMap<String, SChapter>()
    val networkHelper = NetworkHelper()
    private val genericScraper = GenericHtmlScraper(networkHelper.client)

    init {
        Injekt.register(NetworkHelper::class.java, networkHelper)
        Injekt.register(
            Json::class.java,
            Json {
                ignoreUnknownKeys = true
                explicitNulls = false
            },
        )
        (context.applicationContext as? Application)?.let {
            Injekt.register(Application::class.java, it)
        }
    }

    val httpClient: OkHttpClient get() = networkHelper.client

    private fun safePkg(pkg: String): String {
        val cleaned = pkg.replace(Regex("[^a-zA-Z0-9._-]"), "")
        require(cleaned.isNotEmpty() && !cleaned.contains("..")) { "Invalid package name" }
        return cleaned
    }

    private fun apkFileFor(pkg: String) = File(extDir, "${safePkg(pkg)}.apk")

    fun downloadAndInstall(pkg: String, apkUrl: String) {
        val uri = SecurityGuard.validateExternalUrl(apkUrl)
        val req = Request.Builder().url(uri.toString()).build()
        val bytes = httpClient.newCall(req).execute().use { res ->
            if (!res.isSuccessful) throw RuntimeException("APK download HTTP ${res.code}")
            res.body.bytes()
        }
        require(SecurityGuard.isValidApkArchive(bytes)) { "Invalid or oversized APK archive" }
        val safe = safePkg(pkg)
        loaded.remove(safe)
        val file = apkFileFor(safe)
        if (file.exists()) {
            file.setWritable(true)
            file.delete()
        }
        file.writeBytes(bytes)
        file.setReadOnly()
        loadApkSources(safe, file)
        AppLogger.info("EXT", "Installed private extension: $safe")
    }

    fun uninstall(pkg: String) {
        if (pkg.isBlank()) return
        val safe = safePkg(pkg)
        loaded.remove(safe)
        val file = apkFileFor(safe)
        if (file.exists()) {
            file.setWritable(true)
            file.delete()
        }
        AppLogger.info("EXT", "Uninstalled private extension: $safe")
    }

    private fun findSource(src: InstalledSource): CatalogueSource {
        val safe = safePkg(src.pkg)
        val list = loaded[safe] ?: run {
            val f = apkFileFor(safe)
            if (!f.exists()) throw IllegalStateException("Extension package missing for ${src.name}")
            f.setReadOnly()
            loadApkSources(safe, f)
        }
        if (src.rawSourceId.isNotEmpty()) {
            list.firstOrNull { it.id.toString() == src.rawSourceId }?.let { return it }
        }
        val singleLang = src.langs.singleOrNull()?.takeIf { it.isNotBlank() && it != "all" }
        if (singleLang != null) {
            list.firstOrNull { it.lang.equals(singleLang, ignoreCase = true) }?.let { return it }
        }
        return list.firstOrNull { it.lang.equals("en", ignoreCase = true) }
            ?: list.firstOrNull { it.lang.equals("id", ignoreCase = true) }
            ?: list.first()
    }

    private fun loadApkSources(pkg: String, apkFile: File): List<CatalogueSource> {
        val pm = context.packageManager
        @Suppress("DEPRECATION")
        val pkgInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.getPackageArchiveInfo(
                apkFile.absolutePath,
                PackageManager.PackageInfoFlags.of(PackageManager.GET_META_DATA.toLong()),
            )
        } else {
            pm.getPackageArchiveInfo(apkFile.absolutePath, PackageManager.GET_META_DATA)
        } ?: throw IllegalStateException("Unable to read extension manifest")

        val meta = pkgInfo.applicationInfo?.metaData
        val rawClasses = meta?.getString("tachiyomi.extension.class")
            ?: throw IllegalStateException("Missing extension class metadata")
        val basePkg = pkgInfo.packageName ?: pkg

        val optDir = File(context.codeCacheDir, "ext_odex/$pkg").apply { mkdirs() }
        val loader = DexClassLoader(apkFile.absolutePath, optDir.absolutePath, null, context.classLoader)

        val out = mutableListOf<CatalogueSource>()
        for (entry in rawClasses.split(';')) {
            val trimmed = entry.trim()
            if (trimmed.isEmpty()) continue
            val clsName = if (trimmed.startsWith(".")) "$basePkg$trimmed" else trimmed
            val clazz = Class.forName(clsName, false, loader)
            val inst = clazz.getDeclaredConstructor().newInstance()
            when (inst) {
                is SourceFactory -> inst.createSources().filterIsInstance<CatalogueSource>().forEach(out::add)
                is CatalogueSource -> out.add(inst)
            }
        }
        require(out.isNotEmpty()) { "No sources found inside extension" }
        loaded[pkg] = out
        return out
    }

    fun getFeed(src: InstalledSource, page: Int, popular: Boolean, query: String? = null): List<MangaCard> {
        if (src.pkg.isBlank()) {
            return genericScraper.getFeed(src, page, query)
        }
        val ext = findSource(src)
        val mp = runBlocking {
            when {
                !query.isNullOrBlank() -> ext.getSearchManga(page, query, FilterList())
                popular -> ext.getPopularManga(page)
                ext.supportsLatest -> {
                    val latest = try {
                        ext.getLatestUpdates(page)
                    } catch (_: UnsupportedOperationException) {
                        ext.getPopularManga(page)
                    }
                    if (latest.mangas.isEmpty()) ext.getPopularManga(page) else latest
                }
                else -> ext.getPopularManga(page)
            }
        }
        AppLogger.info("EXT", "${ext.name} (${ext.lang}) page=$page popular=$popular -> ${mp.mangas.size} mangas")
        val base = (ext as? HttpSource)?.baseUrl?.trimEnd('/') ?: src.baseUrl
        return mp.mangas.map { m ->
            mangaCache["${src.id}|${m.url}"] = m
            MangaCard(
                sourceId = src.id,
                sourceName = src.name,
                url = m.url,
                title = m.title.ifBlank { m.url },
                coverUrl = normalizeCover(m.thumbnail_url.orEmpty(), base),
                genres = m.genre?.split(',')?.map { it.trim() }?.filter { it.isNotEmpty() }.orEmpty(),
                lang = src.langs.firstOrNull() ?: "en",
            )
        }
    }

    fun getDetails(src: InstalledSource, mangaUrl: String, readSet: Set<String>): MangaDetailModel {
        if (src.pkg.isBlank()) {
            return genericScraper.getDetails(src, mangaUrl, readSet)
        }
        val ext = findSource(src)
        val req = mangaCache["${src.id}|$mangaUrl"] ?: SManga.create().apply { url = mangaUrl }
        val (detail, chapters) = runBlocking {
            val upd = ext.getMangaUpdate(req, emptyList(), fetchDetails = true, fetchChapters = true)
            if (upd != null) {
                (upd.manga?.invoke() ?: req) to (upd.chapters?.invoke() ?: emptyList())
            } else {
                ext.getMangaDetails(req) to ext.getChapterList(req)
            }
        }
        val base = (ext as? HttpSource)?.baseUrl?.trimEnd('/') ?: src.baseUrl
        val mapped = chapters.mapIndexed { idx, c ->
            chapterCache["${src.id}|${c.url}"] = c
            val num = if (c.chapter_number >= 0f) c.chapter_number.toDouble() else (chapters.size - idx).toDouble()
            ChapterItem(
                url = c.url,
                name = c.name.ifBlank { "Chapter $num" },
                number = num,
                dateUpload = c.date_upload,
                scanlator = c.scanlator,
                isRead = readSet.contains(c.url),
            )
        }
        val normalized = if (mapped.size == 1) {
            listOf(mapped.first().copy(name = "Oneshot"))
        } else {
            mapped
        }
        return MangaDetailModel(
            sourceId = src.id,
            sourceName = src.name,
            url = mangaUrl,
            title = detail.title.ifBlank { mangaUrl },
            coverUrl = normalizeCover(detail.thumbnail_url.orEmpty(), base),
            author = detail.author.orEmpty(),
            artist = detail.artist.orEmpty(),
            description = detail.description.orEmpty(),
            genres = detail.genre?.split(',')?.map { it.trim() }?.filter { it.isNotEmpty() }.orEmpty(),
            status = detail.status,
            chapters = normalized,
        )
    }

    fun getPages(src: InstalledSource, chapterUrl: String): List<String> {
        if (src.pkg.isBlank()) {
            return genericScraper.getPages(src, chapterUrl)
        }
        val ext = findSource(src)
        val ch = chapterCache["${src.id}|$chapterUrl"] ?: SChapter.create().apply { url = chapterUrl }
        val pages = runBlocking { ext.getPageList(ch) }
        return pages.mapNotNull { p ->
            val img = p.imageUrl
            if (!img.isNullOrBlank()) img else p.url.takeIf { it.isNotBlank() }
        }
    }

    fun getImageHeaders(src: InstalledSource): Map<String, String> {
        if (src.pkg.isBlank()) {
            return mapOf(
                "Referer" to "${src.baseUrl.trimEnd('/')}/",
                "User-Agent" to networkHelper.defaultUserAgentProvider(),
            )
        }
        val ext = findSource(src) as? HttpSource ?: return emptyMap()
        val out = mutableMapOf<String, String>()
        val h = ext.headers
        for (i in 0 until h.size) out[h.name(i)] = h.value(i)
        return out
    }

    private fun normalizeCover(raw: String, base: String): String {
        val t = raw.trim()
        return when {
            t.isEmpty() -> ""
            t.startsWith("//") -> "https:$t"
            t.startsWith("/") -> "$base$t"
            else -> t
        }
    }
}
