package com.komik.koma.core.ext

import com.komik.koma.core.data.AppLogger
import com.komik.koma.core.model.ChapterItem
import com.komik.koma.core.model.InstalledSource
import com.komik.koma.core.model.MangaCard
import com.komik.koma.core.model.MangaDetailModel
import com.komik.koma.core.security.SecurityGuard
import okhttp3.OkHttpClient
import okhttp3.Request
import org.jsoup.Jsoup
import org.jsoup.nodes.Document
import org.jsoup.nodes.Element
import java.net.URI
import java.net.URLEncoder

/**
 * Jsoup + OkHttp scraper for raw websites added via "Add Website by URL"
 * (where `pkg` is empty and no extension APK is installed).
 */
class GenericHtmlScraper(private val client: OkHttpClient) {
    private fun fetchDoc(url: String, referer: String): Document {
        val uri = SecurityGuard.validateExternalUrl(url)
        val req = Request.Builder()
            .url(uri.toString())
            .header("Referer", "$referer/")
            .build()
        client.newCall(req).execute().use { res ->
            if (!res.isSuccessful) throw RuntimeException("HTTP ${res.code}")
            val html = res.body.string()
            return Jsoup.parse(html, uri.toString())
        }
    }

    private fun isNavOrAd(el: Element, excludeRecommendationWidgets: Boolean = true): Boolean {
        val insideContent = el.closest("main, article") != null
        var cur = el.parent()
        while (cur != null) {
            val tag = cur.tagName().lowercase()
            if (tag == "body" || tag == "html") break
            if (tag == "nav" || tag == "aside") return true
            if ((tag == "header" || tag == "footer") && !insideContent) return true
            val cls = cur.className().lowercase()
            val id = cur.id().lowercase()
            if (cls.contains("sidebar") || id == "sidebar" || id == "secondary" ||
                cls.contains("logo") || cls.contains("advertisement") || cls.contains("code-block")
            ) {
                return true
            }
            if (excludeRecommendationWidgets && (
                    cls.contains("related") || id.contains("related") ||
                    cls.contains("recommend") || id.contains("recommend") ||
                    cls.contains("similar") || id.contains("similar") ||
                    cls.contains("suggest") || cls.contains("popular") ||
                    cls.contains("widget") || cls.contains("slider") ||
                    cls.contains("carousel") || cls.contains("trending") ||
                    cls.contains("random")
                )
            ) {
                return true
            }
            cur = cur.parent()
        }
        return false
    }

    private fun isExcludedNavPath(lowerPath: String): Boolean {
        val p = lowerPath.trim('/')
        if (p.isEmpty()) return true
        val blockedPrefixes = listOf(
            "genre/", "genres/", "tag/", "tags/", "category/", "categories/",
            "author/", "artist/", "character/", "parody/", "group/", "collection/",
            "page/", "user/", "login", "register", "bookmark", "history",
            "top-", "ranking",
        )
        if (p == "manga" || p == "komik" || p == "top" || p == "latest" || p == "popular") return true
        return blockedPrefixes.any { p.startsWith(it) }
    }

    fun getFeed(src: InstalledSource, page: Int, query: String?): List<MangaCard> {
        val base = src.baseUrl.trimEnd('/')
        val url = if (!query.isNullOrBlank()) {
            val q = URLEncoder.encode(query.trim(), "UTF-8")
            "$base/?s=$q"
        } else if (page <= 1) {
            base
        } else {
            "$base/page/$page/"
        }
        val doc = fetchDoc(url, base)
        val finalBase = try {
            val u = URI(doc.location())
            "${u.scheme}://${u.host}"
        } catch (_: Throwable) { base }
        val siteTitle = src.name.trim().lowercase()
        val hostStem = try {
            URI(base).host?.lowercase()?.removePrefix("www.")?.substringBefore('.') ?: ""
        } catch (_: Throwable) { "" }
        val baseHost = try {
            URI(base).host?.lowercase()?.removePrefix("www.") ?: ""
        } catch (_: Throwable) { "" }
        val docHost = try {
            URI(doc.location()).host?.lowercase()?.removePrefix("www.") ?: ""
        } catch (_: Throwable) { "" }

        val ignoredTitles = setOf(
            siteTitle, hostStem, "home", "read", "read now", "read more", "continue",
            "view", "start reading", "original", "originals", "canvas", "my",
            "webtoon", "webtoons", "popular", "popular manga", "most popular",
            "trending", "latest", "manga", "manhwa", "manhua", "doujinshi",
            "novel", "comic", "komik",
        )

        val cardAnchors = doc.select(
            ".animepost a[href], .bsx a[href], .listupd a[href], .utao a[href], .manga-item a[href], .page-item-detail a[href], .c-tabs-item__content a[href]"
        )
        val anchors = when {
            cardAnchors.isNotEmpty() -> cardAnchors
            else -> doc.select("main a[href], article a[href]").ifEmpty { doc.select("a[href]") }
        }
        val out = mutableListOf<MangaCard>()
        val seen = HashSet<String>()
        var skipNav = 0; var skipNoImg = 0; var skipHost = 0; var skipPath = 0; var skipCover = 0; var skipTitle = 0

        for (a in anchors) {
            if (isNavOrAd(a, excludeRecommendationWidgets = false)) { skipNav++; continue }
            val img = a.selectFirst("img") ?: run { skipNoImg++; continue }
            val href = a.absUrl("href").ifBlank { a.attr("href") }.trim()
            if (href.isBlank()) continue
            val linkUri = try { URI(href) } catch (_: Throwable) { null }
            val linkHost = linkUri?.host?.lowercase()?.removePrefix("www.") ?: ""
            val sameSite = linkHost.isEmpty() || baseHost.isEmpty() ||
                linkHost == baseHost || linkHost == docHost ||
                (hostStem.length >= 4 && linkHost.contains(hostStem))
            if (!sameSite) { skipHost++; continue }

            val path = if (linkHost.isNotEmpty() && linkHost != baseHost && linkHost != docHost) {
                href
            } else {
                buildString {
                    append(linkUri?.rawPath ?: href)
                    if (!linkUri?.rawQuery.isNullOrBlank()) append("?").append(linkUri?.rawQuery)
                }.ifBlank { href }
            }
            if (isExcludedNavPath(path.lowercase())) { skipPath++; continue }

            val cover = (img.attr("data-src")
                .ifBlank { img.attr("data-lazy-src") }
                .ifBlank { img.attr("data-original") }
                .ifBlank { img.attr("data-cfsrc") }
                .ifBlank { img.attr("src") }).trim()
            val absCover = when {
                cover.startsWith("//") -> "https:$cover"
                cover.startsWith("/") -> "$finalBase$cover"
                else -> cover
            }
            val lowerCover = absCover.lowercase()
            if (absCover.isBlank() || absCover.startsWith("data:") || lowerCover.endsWith(".svg") ||
                lowerCover.contains("logo") || lowerCover.contains("favicon") || lowerCover.contains("avatar")
            ) {
                skipCover++
                continue
            }

            var title = a.attr("title").ifBlank { img.attr("alt") }.ifBlank { a.text() }.replace(Regex("\\s+"), " ").trim()
            title = title.replace(Regex("^(?:Manga|Manhwa|Manhua|Doujinshi)(?=[A-Z])"), "").trim()
            val tl = title.lowercase()
            if (title.length < 2 || title.length > 140 ||
                Regex("^[\\d\\s.#\"']+$").matches(title) ||
                ignoredTitles.contains(tl) || tl.startsWith("top ") || tl.startsWith("most ")
            ) {
                skipTitle++
                continue
            }
            if (!seen.add(path)) continue
            out.add(
                MangaCard(
                    sourceId = src.id,
                    sourceName = src.name,
                    url = path,
                    title = title,
                    coverUrl = absCover,
                    lang = src.langs.firstOrNull() ?: "en",
                )
            )
            if (out.size >= 60) break
        }
        AppLogger.info(
            "SCRAPE",
            "$url -> final=${doc.location()} title='${doc.title().take(40)}' anchors=${anchors.size} out=${out.size} skip(nav=$skipNav noImg=$skipNoImg host=$skipHost path=$skipPath cover=$skipCover title=$skipTitle)",
        )
        return out
    }

    fun getDetails(src: InstalledSource, mangaUrl: String, readSet: Set<String>): MangaDetailModel {
        val base = src.baseUrl.trimEnd('/')
        val fullUrl = if (mangaUrl.startsWith("http")) mangaUrl else "$base/${mangaUrl.trimStart('/')}"
        val doc = fetchDoc(fullUrl, base)
        val ogTitle = doc.selectFirst("meta[property=og:title]")?.attr("content")?.trim().orEmpty()
        val title = doc.selectFirst("h1, .entry-title, .post-title")?.text()?.trim().orEmpty()
            .ifBlank { ogTitle }
            .ifBlank { mangaUrl }
        val coverEl = doc.selectFirst(".thumb img, .summary_image img, .infox img, article img, main img")
        val cover = coverEl?.let {
            it.attr("data-src").ifBlank { it.attr("data-lazy-src") }.ifBlank { it.attr("src") }.trim()
        }.orEmpty()
        val desc = doc.selectFirst(".entry-content p, .summary__content, .description, [itemprop=description]")?.text()?.trim().orEmpty()

        val baseHost = try { URI(base).host?.lowercase()?.removePrefix("www.") ?: "" } catch (_: Throwable) { "" }
        val hostStem = baseHost.substringBefore('.')
        val docHost = try { URI(doc.location()).host?.lowercase()?.removePrefix("www.") ?: "" } catch (_: Throwable) { "" }
        val chapters = mutableListOf<ChapterItem>()
        val seenCh = HashSet<String>()
        val primaryLinks = doc.select(
            "#chapterlist a[href], #chapter_list a[href], .chapter_list a[href], #Daftar_Chapter a[href], #daftar_chapter a[href], .daftar_chapter a[href], .listchapter a[href], .bxcl a[href], .listeps a[href], .eps_lst a[href], .lchx a[href], .wp-manga-chapter a[href], .eplister a[href], .chapter-list a[href], [id*=chapter] a[href], [class*=chapter] a[href]"
        )
        val candidateLinks = if (primaryLinks.isNotEmpty()) primaryLinks else doc.select("main a[href], article a[href], body a[href]")
        val chapterTextRe = Regex("""(?i)\b(?:chapter|ch\.?|episode|ep\.?)\s*\d+""")
        val chapterHrefRe = Regex("""(?i)(?:/chapter|/ch[-_/]|/episode|/ep[-_/]|/baca[-_/]|-\d+(?:/|$))""")

        for (a in candidateLinks) {
            if (isNavOrAd(a)) continue
            val href = a.absUrl("href").ifBlank { a.attr("href") }.trim()
            if (href.isBlank()) continue
            val linkUri = try { URI(href) } catch (_: Throwable) { null }
            val linkHost = linkUri?.host?.lowercase()?.removePrefix("www.") ?: ""
            val sameSite = linkHost.isEmpty() || baseHost.isEmpty() ||
                linkHost == baseHost || linkHost == docHost ||
                (hostStem.length >= 4 && linkHost.contains(hostStem))
            if (!sameSite) continue
            val path = buildString {
                append(linkUri?.rawPath ?: href)
                if (!linkUri?.rawQuery.isNullOrBlank()) append("?").append(linkUri?.rawQuery)
            }.ifBlank { href }
            if (path.isBlank() || path == mangaUrl || path == "/" || !seenCh.add(path)) continue
            val text = a.text().replace(Regex("\\s+"), " ").trim()
            if (primaryLinks.isEmpty() && !chapterTextRe.containsMatchIn(text) && !chapterHrefRe.containsMatchIn(path)) {
                continue
            }
            val numMatch = Regex("""(\d+(?:\.\d+)?)""").find(text) ?: Regex("""(\d+(?:\.\d+)?)""").find(path)
            val num = numMatch?.groupValues?.getOrNull(1)?.toDoubleOrNull() ?: (chapters.size + 1).toDouble()
            chapters.add(
                ChapterItem(
                    url = path,
                    name = text.ifBlank { "Chapter $num" },
                    number = num,
                    dateUpload = 0L,
                    isRead = readSet.contains(path),
                )
            )
        }
        if (chapters.isEmpty()) {
            val readBtn = doc.selectFirst("a[href]:matchesOwn((?i)^read(\\s+now|\\s+online)?$)")
            val target = readBtn?.absUrl("href")?.ifBlank { readBtn.attr("href") }?.removePrefix(base) ?: mangaUrl
            chapters.add(
                ChapterItem(
                    url = target,
                    name = "Oneshot",
                    number = 1.0,
                    dateUpload = 0L,
                    isRead = readSet.contains(target),
                )
            )
        } else if (chapters.size == 1) {
            chapters[0] = chapters[0].copy(name = "Oneshot")
        }

        return MangaDetailModel(
            sourceId = src.id,
            sourceName = src.name,
            url = mangaUrl,
            title = title,
            coverUrl = cover,
            author = "",
            artist = "",
            description = desc,
            genres = doc.select(".genres-content a, .mgen a, .genre-info a").map { it.text().trim() }.filter { it.isNotEmpty() },
            status = 0,
            chapters = chapters,
        )
    }

    fun getPages(src: InstalledSource, chapterUrl: String): List<String> {
        val base = src.baseUrl.trimEnd('/')
        val fullUrl = if (chapterUrl.startsWith("http")) chapterUrl else "$base/${chapterUrl.trimStart('/')}"
        val doc = fetchDoc(fullUrl, base)
        val specificImgs = doc.select("#readerarea img, .reading-content img, #Baca_Komik img, #chimg-auh img, #_imageList img, .viewer_img img")
        val imgs = if (specificImgs.isNotEmpty()) specificImgs else doc.select("main img, article img")
        return imgs.mapNotNull { img ->
            if (isNavOrAd(img)) return@mapNotNull null
            val parent = img.parent()
            if (parent != null && parent.tagName().equals("a", ignoreCase = true)) {
                val href = parent.attr("href").trim().lowercase()
                if (href.isNotEmpty() && !href.startsWith("#")) {
                    val isImgHref = Regex("""\.(?:webp|jpg|jpeg|png|avif|gif)(?:\?|$)""").containsMatchIn(href)
                    val isPagerHref = Regex("""(?:/p/\d+|/\d+/?$|[?&](?:page|p)=\d+|/read(?:er)?(?:/|$))""").containsMatchIn(href)
                    if (!isImgHref && !isPagerHref) return@mapNotNull null
                }
            }
            val raw = img.attr("data-src").ifBlank { img.attr("data-lazy-src") }.ifBlank { img.attr("data-original") }.ifBlank { img.attr("src") }.trim()
            if (raw.isBlank() || raw.startsWith("data:") || raw.endsWith(".svg") || raw.endsWith(".gif") ||
                raw.lowercase().contains("logo") || raw.lowercase().contains("avatar")
            ) {
                return@mapNotNull null
            }
            when {
                raw.startsWith("//") -> "https:$raw"
                raw.startsWith("/") -> "$base$raw"
                else -> raw
            }
        }.distinct()
    }
}
