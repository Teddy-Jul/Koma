use async_trait::async_trait;
use scraper::{Html, Selector};
use serde::{Deserialize, Serialize};
use std::collections::HashSet;

use crate::compare::parse_chapter_number;
use crate::models::{
    ChapterPages, ChapterSummary, MangaDetail, MangaSummary, MangaType, SourceInfo,
};
use crate::sources::MangaSource;

const UA: &str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36";

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum SitePreset {
    Komiku,
    MangaStream,
    Madara,
    Generic,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CustomSourceConfig {
    pub id: String,
    pub name: String,
    pub base_url: String,
    pub langs: Vec<String>,
    pub description: String,
    pub preset: SitePreset,
}

pub struct CustomSiteSource {
    config: CustomSourceConfig,
    client: reqwest::Client,
}

impl CustomSiteSource {
    pub fn new(config: CustomSourceConfig, client: reqwest::Client) -> Self {
        Self { config, client }
    }

    async fn fetch_html(&self, url: &str) -> Result<String, String> {
        let res = self
            .client
            .get(url)
            .header("User-Agent", UA)
            .header("Referer", format!("{}/", self.config.base_url.trim_end_matches('/')))
            .send()
            .await
            .map_err(|e| e.to_string())?;
        if !res.status().is_success() {
            return Err(format!("{} HTTP {}", self.config.name, res.status()));
        }
        res.text().await.map_err(|e| e.to_string())
    }

    fn base(&self) -> &str {
        self.config.base_url.trim_end_matches('/')
    }
}

/// Auto-detect which manga site theme a URL uses by inspecting homepage HTML.
pub fn detect_preset(html: &str, url: &str) -> SitePreset {
    if url.contains("komiku") || html.contains("bgei") || html.contains("Daftar_Chapter") {
        return SitePreset::Komiku;
    }
    if html.contains("listupd") || html.contains("bsx") || html.contains("readerarea") {
        return SitePreset::MangaStream;
    }
    if html.contains("page-item-detail") || html.contains("wp-manga") || html.contains("reading-content") {
        return SitePreset::Madara;
    }
    SitePreset::Generic
}

fn normalize_url(base: &str, url: &str) -> String {
    if url.starts_with("//") {
        format!("https:{url}")
    } else if url.starts_with('/') {
        format!("{base}{url}")
    } else {
        url.to_string()
    }
}

fn slug_from_url(href: &str) -> String {
    let trimmed = href.trim();
    let path = if let Some(idx) = trimmed.find("://") {
        let rest = &trimmed[idx + 3..];
        rest.find('/').map(|s| &rest[s..]).unwrap_or("")
    } else {
        trimmed
    };
    path.trim_start_matches('/')
        .trim_start_matches("manga/")
        .trim_start_matches("komik/")
        .trim_start_matches("series/")
        .trim_end_matches('/')
        .to_string()
}

fn parse_cards_by_preset(
    html: &str,
    config: &CustomSourceConfig,
) -> Vec<MangaSummary> {
    let doc = Html::parse_document(html);
    let base = config.base_url.trim_end_matches('/');

    let (card_q, link_q, title_q, img_q, ch_q) = match config.preset {
        SitePreset::Komiku => (".bge", ".kan a, .bgei a, a", ".kan h3, h3, h4", ".bgei img, img", ".new1 a, .up"),
        SitePreset::MangaStream => (".bs, .utao .uta", ".bsx a, a", ".tt, h3, h4, a", "img", ".epxs, .lsch a, span.ep"),
        SitePreset::Madara => (".page-item-detail, .c-tabs-item__content", ".item-thumb a, .post-title a, a", ".post-title h3, .post-title a, h3", "img", ".chapter-item .chapter a, .latest-chap .chapter a"),
        SitePreset::Generic => ("article, .card, .item, li", "a", "h2, h3, h4, a", "img", "span, .chapter"),
    };

    let card_sel = Selector::parse(card_q).unwrap();
    let link_sel = Selector::parse(link_q).unwrap();
    let title_sel = Selector::parse(title_q).unwrap();
    let img_sel = Selector::parse(img_q).unwrap();
    let ch_sel = Selector::parse(ch_q).unwrap();

    let mut results = Vec::new();
    let mut seen = HashSet::new();

    for card in doc.select(&card_sel) {
        let href = card
            .select(&link_sel)
            .next()
            .and_then(|el| el.value().attr("href"))
            .unwrap_or("");
        let id = slug_from_url(href);
        if id.is_empty() || !seen.insert(id.clone()) {
            continue;
        }

        let title = card
            .select(&title_sel)
            .next()
            .map(|el| el.text().collect::<String>().trim().to_string())
            .unwrap_or_default();
        if title.is_empty() || title.len() > 140 {
            continue;
        }

        let cover_url = card
            .select(&img_sel)
            .next()
            .and_then(|img| {
                img.value()
                    .attr("data-src")
                    .or_else(|| img.value().attr("data-lazy-src"))
                    .or_else(|| img.value().attr("src"))
            })
            .map(|u| normalize_url(base, u))
            .unwrap_or_default();

        let latest_ch = card
            .select(&ch_sel)
            .next()
            .map(|el| el.text().collect::<String>().trim().to_string())
            .filter(|s| !s.is_empty());

        let chapter_number = parse_chapter_number(latest_ch.as_deref());

        results.push(MangaSummary {
            id,
            source_id: config.id.clone(),
            source_name: config.name.clone(),
            title,
            cover_url,
            latest_chapter: latest_ch,
            chapter_number,
            manga_type: MangaType::Unknown,
            status: None,
            langs: config.langs.clone(),
            alternatives: vec![],
        });
    }

    results
}

#[async_trait]
impl MangaSource for CustomSiteSource {
    fn info(&self) -> SourceInfo {
        SourceInfo {
            id: self.config.id.clone(),
            name: self.config.name.clone(),
            base_url: self.config.base_url.clone(),
            langs: self.config.langs.clone(),
            description: self.config.description.clone(),
            enabled: true,
        }
    }

    fn image_headers(&self) -> Vec<(&'static str, &'static str)> {
        // Static UA; dynamic referer is handled by reqwest defaults if needed
        vec![("User-Agent", UA)]
    }

    async fn get_latest(&self, page: u32, _langs: &[String]) -> Result<Vec<MangaSummary>, String> {
        let base = self.base();
        let url = match self.config.preset {
            SitePreset::Komiku => {
                if page <= 1 { format!("{base}/pustaka/") } else { format!("{base}/pustaka/page/{page}/") }
            }
            SitePreset::MangaStream | SitePreset::Madara => {
                if page <= 1 { format!("{base}/manga/") } else { format!("{base}/manga/page/{page}/") }
            }
            SitePreset::Generic => base.to_string(),
        };

        let html = match self.fetch_html(&url).await {
            Ok(h) => h,
            Err(_) if url != base => self.fetch_html(base).await?,
            Err(e) => return Err(e),
        };
        Ok(parse_cards_by_preset(&html, &self.config))
    }

    async fn search(
        &self,
        query: &str,
        _page: u32,
        _langs: &[String],
    ) -> Result<Vec<MangaSummary>, String> {
        let base = self.base();
        let encoded: String = url::form_urlencoded::byte_serialize(query.as_bytes()).collect();
        let url = match self.config.preset {
            SitePreset::Madara => format!("{base}/?s={encoded}&post_type=wp-manga"),
            _ => format!("{base}/?s={encoded}"),
        };
        let html = self.fetch_html(&url).await?;
        Ok(parse_cards_by_preset(&html, &self.config))
    }

    async fn get_manga_details(
        &self,
        manga_id: &str,
        _langs: &[String],
    ) -> Result<MangaDetail, String> {
        let base = self.base();
        let clean = manga_id.trim_matches('/');
        let path_prefix = match self.config.preset {
            SitePreset::MangaStream => "komik",
            _ => "manga",
        };
        let html = match self.fetch_html(&format!("{base}/{path_prefix}/{clean}/")).await {
            Ok(h) => h,
            Err(_) => self.fetch_html(&format!("{base}/manga/{clean}/")).await?,
        };
        let doc = Html::parse_document(&html);

        let title = Selector::parse("h1, .entry-title, #Judul h1")
            .ok()
            .and_then(|s| doc.select(&s).next())
            .map(|el| el.text().collect::<String>().trim().to_string())
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| clean.to_string());

        let cover_url = Selector::parse(".thumb img, .summary_image img, .ims img")
            .ok()
            .and_then(|s| doc.select(&s).next())
            .and_then(|img| img.value().attr("data-src").or_else(|| img.value().attr("src")))
            .map(|u| normalize_url(base, u))
            .unwrap_or_default();

        let description = Selector::parse(".entry-content p, .summary__content p, .desc, #Sinopsis p")
            .ok()
            .and_then(|s| doc.select(&s).next())
            .map(|el| el.text().collect::<String>().trim().to_string())
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| "No synopsis available.".to_string());

        let genres = Selector::parse(".mgen a, .genres-content a, ul.genre li a")
            .ok()
            .map(|sel| {
                doc.select(&sel)
                    .map(|el| el.text().collect::<String>().trim().to_string())
                    .filter(|s| !s.is_empty())
                    .collect()
            })
            .unwrap_or_default();

        let mut chapters = Vec::new();
        let mut seen = HashSet::new();
        if let Ok(ch_sel) = Selector::parse(
            "#chapterlist li a, .wp-manga-chapter a, #Daftar_Chapter td.judulseries a",
        ) {
            for a in doc.select(&ch_sel) {
                let href = match a.value().attr("href") {
                    Some(h) => h,
                    None => continue,
                };
                let ch_id = slug_from_url(href);
                if ch_id.is_empty() || !seen.insert(ch_id.clone()) {
                    continue;
                }
                let raw_title = a.text().collect::<String>().trim().to_string();
                let num = parse_chapter_number(Some(&raw_title));
                let number = if num > 0.0 {
                    if num.fract() == 0.0 { format!("{}", num as i64) } else { num.to_string() }
                } else {
                    raw_title.clone()
                };
                chapters.push(ChapterSummary {
                    id: ch_id,
                    number,
                    title: Some(raw_title),
                    released_at: None,
                    lang: self.config.langs.first().cloned(),
                });
            }
        }

        Ok(MangaDetail {
            id: clean.to_string(),
            source_id: self.config.id.clone(),
            source_name: self.config.name.clone(),
            title,
            cover_url,
            manga_type: MangaType::Unknown,
            status: None,
            author: None,
            description,
            genres,
            chapters,
        })
    }

    async fn get_chapter_pages(
        &self,
        chapter_id: &str,
        manga_id: Option<&str>,
    ) -> Result<ChapterPages, String> {
        let base = self.base();
        let clean = chapter_id.trim_matches('/');
        let html = self.fetch_html(&format!("{base}/{clean}/")).await?;
        let doc = Html::parse_document(&html);

        let title = Selector::parse("h1, .entry-title")
            .ok()
            .and_then(|s| doc.select(&s).next())
            .map(|el| el.text().collect::<String>().trim().to_string())
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| clean.to_string());

        let pages = Selector::parse("#readerarea img, .reading-content img, #Baca_Komik img")
            .ok()
            .map(|sel| {
                doc.select(&sel)
                    .filter_map(|img| {
                        img.value()
                            .attr("data-src")
                            .or_else(|| img.value().attr("data-lazy-src"))
                            .or_else(|| img.value().attr("src"))
                            .map(|u| normalize_url(base, u))
                    })
                    .filter(|u| !u.is_empty() && !u.contains("loading"))
                    .collect()
            })
            .unwrap_or_default();

        Ok(ChapterPages {
            chapter_id: clean.to_string(),
            manga_id: manga_id.unwrap_or("").to_string(),
            source_id: self.config.id.clone(),
            title,
            pages,
            prev_chapter_id: None,
            next_chapter_id: None,
        })
    }
}

/// Curated list of downloadable/installable source presets (like Tachiyomi extensions).
pub fn builtin_catalog() -> Vec<CustomSourceConfig> {
    vec![
        CustomSourceConfig {
            id: "komiku-org".to_string(),
            name: "Komiku.org".to_string(),
            base_url: "https://komiku.org".to_string(),
            langs: vec!["id".to_string()],
            description: "Komiku mirror (.org) Indonesian manga & manhwa".to_string(),
            preset: SitePreset::Komiku,
        },
        CustomSourceConfig {
            id: "keikomik".to_string(),
            name: "KeiKomik".to_string(),
            base_url: "https://keikomik.com".to_string(),
            langs: vec!["id".to_string()],
            description: "KeiKomik Indonesian manga & manhwa (MangaStream layout)".to_string(),
            preset: SitePreset::MangaStream,
        },
        CustomSourceConfig {
            id: "kiryuu".to_string(),
            name: "Kiryuu".to_string(),
            base_url: "https://kiryuu.id".to_string(),
            langs: vec!["id".to_string()],
            description: "Kiryuu.id Indonesian manga, manhwa & manhua".to_string(),
            preset: SitePreset::MangaStream,
        },
        CustomSourceConfig {
            id: "westmanga".to_string(),
            name: "WestManga".to_string(),
            base_url: "https://westmanga.fun".to_string(),
            langs: vec!["id".to_string()],
            description: "WestManga Indonesian manga & manhwa".to_string(),
            preset: SitePreset::MangaStream,
        },
    ]
}
