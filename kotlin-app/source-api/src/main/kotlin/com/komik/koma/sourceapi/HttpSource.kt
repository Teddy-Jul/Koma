package eu.kanade.tachiyomi.source.online

import eu.kanade.tachiyomi.network.NetworkHelper
import eu.kanade.tachiyomi.network.asObservableSuccess
import eu.kanade.tachiyomi.source.CatalogueSource
import eu.kanade.tachiyomi.source.model.FilterList
import eu.kanade.tachiyomi.source.model.MangasPage
import eu.kanade.tachiyomi.source.model.Page
import eu.kanade.tachiyomi.source.model.SChapter
import eu.kanade.tachiyomi.source.model.SManga
import eu.kanade.tachiyomi.util.asJsoup
import okhttp3.Headers
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import org.jsoup.nodes.Document
import org.jsoup.nodes.Element
import rx.Observable
import uy.kohesive.injekt.injectLazy

abstract class HttpSource : CatalogueSource {
    protected val network: NetworkHelper by injectLazy()
    abstract val baseUrl: String
    open val versionId: Int = 1

    override val id: Long by lazy {
        val key = "${name.lowercase()}/$lang/$versionId"
        val bytes = java.security.MessageDigest.getInstance("MD5").digest(key.toByteArray())
        (0..7).map { (bytes[it].toLong() and 0xff) shl (8 * (7 - it)) }
            .reduce(Long::or) and Long.MAX_VALUE
    }

    open val headers: Headers by lazy { headersBuilder().build() }
    open val client: OkHttpClient get() = network.client

    protected open fun headersBuilder(): Headers.Builder = Headers.Builder().apply {
        add("User-Agent", network.defaultUserAgentProvider())
    }

    override fun fetchPopularManga(page: Int): Observable<MangasPage> =
        client.newCall(popularMangaRequest(page)).asObservableSuccess().map { popularMangaParse(it) }

    protected open fun popularMangaRequest(page: Int): Request =
        throw UnsupportedOperationException("Not implemented")
    protected open fun popularMangaParse(response: Response): MangasPage =
        throw UnsupportedOperationException("Not implemented")

    override fun fetchSearchManga(page: Int, query: String, filters: FilterList): Observable<MangasPage> =
        client.newCall(searchMangaRequest(page, query, filters)).asObservableSuccess().map { searchMangaParse(it) }

    protected open fun searchMangaRequest(page: Int, query: String, filters: FilterList): Request =
        throw UnsupportedOperationException("Not implemented")
    protected open fun searchMangaParse(response: Response): MangasPage =
        throw UnsupportedOperationException("Not implemented")

    override fun fetchLatestUpdates(page: Int): Observable<MangasPage> =
        client.newCall(latestUpdatesRequest(page)).asObservableSuccess().map { latestUpdatesParse(it) }

    protected open fun latestUpdatesRequest(page: Int): Request =
        throw UnsupportedOperationException("Not implemented")
    protected open fun latestUpdatesParse(response: Response): MangasPage =
        throw UnsupportedOperationException("Not implemented")

    @Suppress("OVERRIDE_DEPRECATION")
    override fun fetchMangaDetails(manga: SManga): Observable<SManga> =
        client.newCall(mangaDetailsRequest(manga)).asObservableSuccess().map { response ->
            mangaDetailsParse(response).apply { initialized = true }
        }

    open fun mangaDetailsRequest(manga: SManga): Request =
        Request.Builder().url(baseUrl + manga.url).headers(headers).build()

    protected open fun mangaDetailsParse(response: Response): SManga =
        throw UnsupportedOperationException("Not implemented")

    @Suppress("OVERRIDE_DEPRECATION")
    override fun fetchChapterList(manga: SManga): Observable<List<SChapter>> =
        client.newCall(chapterListRequest(manga)).asObservableSuccess().map { chapterListParse(it) }

    open fun chapterListRequest(manga: SManga): Request =
        Request.Builder().url(baseUrl + manga.url).headers(headers).build()

    protected open fun chapterListParse(response: Response): List<SChapter> =
        throw UnsupportedOperationException("Not implemented")

    @Suppress("OVERRIDE_DEPRECATION")
    override fun fetchPageList(chapter: SChapter): Observable<List<Page>> =
        client.newCall(pageListRequest(chapter)).asObservableSuccess().map { pageListParse(it) }

    open fun pageListRequest(chapter: SChapter): Request =
        Request.Builder().url(baseUrl + chapter.url).headers(headers).build()

    protected open fun pageListParse(response: Response): List<Page> =
        throw UnsupportedOperationException("Not implemented")

    open fun fetchImageUrl(page: Page): Observable<String> =
        client.newCall(imageUrlRequest(page)).asObservableSuccess().map { imageUrlParse(it) }

    open fun imageUrlRequest(page: Page): Request =
        Request.Builder().url(page.url).headers(headers).build()

    protected open fun imageUrlParse(response: Response): String =
        throw UnsupportedOperationException("Not implemented")

    fun SManga.setUrlWithoutDomain(url: String) {
        this.url = getUrlWithoutDomain(url)
    }

    fun SChapter.setUrlWithoutDomain(url: String) {
        this.url = getUrlWithoutDomain(url)
    }

    private fun getUrlWithoutDomain(orig: String): String {
        return try {
            val uri = java.net.URI(orig.replace(" ", "%20"))
            buildString {
                if (uri.rawPath != null) append(uri.rawPath)
                if (uri.rawQuery != null) append("?").append(uri.rawQuery)
                if (uri.rawFragment != null) append("#").append(uri.rawFragment)
            }
        } catch (_: Exception) {
            orig
        }
    }
}

abstract class ParsedHttpSource : HttpSource() {
    override fun popularMangaParse(response: Response): MangasPage {
        val doc = response.asJsoup()
        val mangas = doc.select(popularMangaSelector()).map { popularMangaFromElement(it) }
        val hasNext = popularMangaNextPageSelector()?.let { doc.selectFirst(it) != null } ?: false
        return MangasPage(mangas, hasNext)
    }

    protected open fun popularMangaSelector(): String = ""
    protected open fun popularMangaFromElement(element: Element): SManga =
        throw UnsupportedOperationException("Not implemented")
    protected open fun popularMangaNextPageSelector(): String? = null

    override fun searchMangaParse(response: Response): MangasPage {
        val doc = response.asJsoup()
        val mangas = doc.select(searchMangaSelector()).map { searchMangaFromElement(it) }
        val hasNext = searchMangaNextPageSelector()?.let { doc.selectFirst(it) != null } ?: false
        return MangasPage(mangas, hasNext)
    }

    protected open fun searchMangaSelector(): String = ""
    protected open fun searchMangaFromElement(element: Element): SManga =
        throw UnsupportedOperationException("Not implemented")
    protected open fun searchMangaNextPageSelector(): String? = null

    override fun latestUpdatesParse(response: Response): MangasPage {
        val doc = response.asJsoup()
        val mangas = doc.select(latestUpdatesSelector()).map { latestUpdatesFromElement(it) }
        val hasNext = latestUpdatesNextPageSelector()?.let { doc.selectFirst(it) != null } ?: false
        return MangasPage(mangas, hasNext)
    }

    protected open fun latestUpdatesSelector(): String = ""
    protected open fun latestUpdatesFromElement(element: Element): SManga =
        throw UnsupportedOperationException("Not implemented")
    protected open fun latestUpdatesNextPageSelector(): String? = null

    override fun mangaDetailsParse(response: Response): SManga =
        mangaDetailsParse(response.asJsoup())

    protected open fun mangaDetailsParse(document: Document): SManga =
        throw UnsupportedOperationException("Not implemented")

    override fun chapterListParse(response: Response): List<SChapter> =
        chapterListParse(response.asJsoup())

    protected open fun chapterListParse(document: Document): List<SChapter> =
        document.select(chapterListSelector()).map { chapterFromElement(it) }

    protected open fun chapterListSelector(): String = ""
    protected open fun chapterFromElement(element: Element): SChapter =
        throw UnsupportedOperationException("Not implemented")

    override fun pageListParse(response: Response): List<Page> =
        pageListParse(response.asJsoup())

    protected open fun pageListParse(document: Document): List<Page> =
        throw UnsupportedOperationException("Not implemented")

    override fun imageUrlParse(response: Response): String =
        imageUrlParse(response.asJsoup())

    protected open fun imageUrlParse(document: Document): String =
        throw UnsupportedOperationException("Not implemented")
}
