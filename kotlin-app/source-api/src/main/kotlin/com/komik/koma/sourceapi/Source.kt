package eu.kanade.tachiyomi.source

import androidx.preference.PreferenceScreen
import eu.kanade.tachiyomi.source.model.FilterList
import eu.kanade.tachiyomi.source.model.MangasPage
import eu.kanade.tachiyomi.source.model.Page
import eu.kanade.tachiyomi.source.model.SChapter
import eu.kanade.tachiyomi.source.model.SManga
import eu.kanade.tachiyomi.source.model.SMangaUpdate
import rx.Observable

interface Source {
    val id: Long
    val name: String
    val lang: String get() = ""
    suspend fun getMangaDetails(manga: SManga): SManga = fetchMangaDetails(manga).toBlocking().first()
    suspend fun getChapterList(manga: SManga): List<SChapter> = fetchChapterList(manga).toBlocking().first()
    suspend fun getPageList(chapter: SChapter): List<Page> = fetchPageList(chapter).toBlocking().first()
    suspend fun getMangaUpdate(
        manga: SManga,
        chapters: List<SChapter>,
        fetchDetails: Boolean,
        fetchChapters: Boolean,
    ): SMangaUpdate? = null

    @Deprecated("Use suspend variant")
    fun fetchMangaDetails(manga: SManga): Observable<SManga> = Observable.empty()

    @Deprecated("Use suspend variant")
    fun fetchChapterList(manga: SManga): Observable<List<SChapter>> = Observable.empty()

    @Deprecated("Use suspend variant")
    fun fetchPageList(chapter: SChapter): Observable<List<Page>> = Observable.empty()
}

interface CatalogueSource : Source {
    override val lang: String
    val supportsLatest: Boolean
    fun getFilterList(): FilterList = FilterList()
    fun fetchPopularManga(page: Int): Observable<MangasPage>
    fun fetchSearchManga(page: Int, query: String, filters: FilterList): Observable<MangasPage>
    fun fetchLatestUpdates(page: Int): Observable<MangasPage>

    suspend fun getPopularManga(page: Int): MangasPage = fetchPopularManga(page).toBlocking().first()
    suspend fun getSearchManga(page: Int, query: String, filters: FilterList): MangasPage =
        fetchSearchManga(page, query, filters).toBlocking().first()
    suspend fun getLatestUpdates(page: Int): MangasPage = fetchLatestUpdates(page).toBlocking().first()
}

interface SourceFactory {
    fun createSources(): List<Source>
}

interface ConfigurableSource : Source {
    fun setupPreferenceScreen(screen: PreferenceScreen)
}
