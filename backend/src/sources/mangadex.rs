use async_trait::async_trait;
use serde::Deserialize;
use std::collections::{HashMap, HashSet};

use crate::compare::parse_chapter_number;
use crate::models::{
    ChapterPages, ChapterSummary, MangaDetail, MangaSummary, MangaType, SourceInfo,
};
use crate::sources::MangaSource;

const API_BASE: &str = "https://api.mangadex.org";
const COVER_BASE: &str = "https://uploads.mangadex.org/covers";
const PAGE_SIZE: u32 = 24;

pub struct MangaDexSource {
    client: reqwest::Client,
}

impl MangaDexSource {
    pub fn new(client: reqwest::Client) -> Self {
        Self { client }
    }
}

#[derive(Deserialize)]
struct MdListResponse<T> {
    data: Vec<T>,
}

#[derive(Deserialize)]
struct MdSingleResponse<T> {
    data: T,
}

#[derive(Deserialize)]
struct MdManga {
    id: String,
    attributes: MdMangaAttrs,
    #[serde(default)]
    relationships: Vec<MdRel>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct MdMangaAttrs {
    title: HashMap<String, String>,
    #[serde(default)]
    description: HashMap<String, String>,
    status: Option<String>,
    original_language: Option<String>,
    last_chapter: Option<String>,
    #[serde(default)]
    tags: Vec<MdTag>,
}

#[derive(Deserialize)]
struct MdTag {
    attributes: Option<MdTagAttrs>,
}

#[derive(Deserialize)]
struct MdTagAttrs {
    name: HashMap<String, String>,
}

#[derive(Deserialize)]
struct MdRel {
    id: String,
    #[serde(rename = "type")]
    rel_type: String,
    attributes: Option<serde_json::Value>,
}

#[derive(Deserialize)]
struct MdChapter {
    id: String,
    attributes: MdChapterAttrs,
    #[serde(default)]
    relationships: Vec<MdRel>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct MdChapterAttrs {
    chapter: Option<String>,
    title: Option<String>,
    translated_language: Option<String>,
    publish_at: Option<String>,
    pages: Option<u32>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct MdAtHome {
    base_url: String,
    chapter: MdAtHomeChapter,
}

#[derive(Deserialize)]
struct MdAtHomeChapter {
    hash: String,
    data: Vec<String>,
}

fn pick_localized(map: &HashMap<String, String>, fallback: &str) -> String {
    map.get("en")
        .or_else(|| map.get("id"))
        .or_else(|| map.get("ja-ro"))
        .or_else(|| map.get("ja"))
        .or_else(|| map.values().next())
        .cloned()
        .unwrap_or_else(|| fallback.to_string())
}

fn map_type(orig_lang: Option<&str>) -> MangaType {
    match orig_lang {
        Some("ko") => MangaType::Manhwa,
        Some("zh") | Some("zh-hk") => MangaType::Manhua,
        Some("ja") => MangaType::Manga,
        _ => MangaType::Unknown,
    }
}

fn extract_cover(manga: &MdManga, size: &str) -> String {
    for rel in &manga.relationships {
        if rel.rel_type == "cover_art" {
            if let Some(attrs) = &rel.attributes {
                if let Some(file_name) = attrs.get("fileName").and_then(|v| v.as_str()) {
                    return format!("{COVER_BASE}/{}/{file_name}.{size}.jpg", manga.id);
                }
            }
        }
    }
    String::new()
}

fn to_summary(manga: MdManga) -> MangaSummary {
    let latest_ch = manga
        .attributes
        .last_chapter
        .as_deref()
        .filter(|s| !s.is_empty())
        .map(|s| format!("Ch. {s}"));
    let chapter_number = parse_chapter_number(manga.attributes.last_chapter.as_deref());
    let cover_url = extract_cover(&manga, "256");

    MangaSummary {
        id: manga.id,
        source_id: "mangadex".to_string(),
        source_name: "MangaDex".to_string(),
        title: pick_localized(&manga.attributes.title, "Untitled"),
        cover_url,
        latest_chapter: latest_ch,
        chapter_number,
        manga_type: map_type(manga.attributes.original_language.as_deref()),
        status: manga.attributes.status,
        langs: vec!["en".to_string(), "id".to_string()],
        alternatives: vec![],
    }
}

#[async_trait]
impl MangaSource for MangaDexSource {
    fn info(&self) -> SourceInfo {
        SourceInfo {
            id: "mangadex".to_string(),
            name: "MangaDex".to_string(),
            base_url: "https://mangadex.org".to_string(),
            langs: vec!["en".to_string(), "id".to_string()],
            description: "Official MangaDex REST API (EN & ID chapters)".to_string(),
            enabled: true,
        }
    }

    fn image_headers(&self) -> Vec<(&'static str, &'static str)> {
        vec![
            ("Referer", "https://mangadex.org/"),
            ("User-Agent", "KomikReader/1.0"),
        ]
    }

    async fn get_latest(&self, page: u32, langs: &[String]) -> Result<Vec<MangaSummary>, String> {
        let offset = page.saturating_sub(1) * PAGE_SIZE;
        let mut req = self
            .client
            .get(format!("{API_BASE}/manga"))
            .header("User-Agent", "KomikReader/1.0")
            .query(&[
                ("limit", PAGE_SIZE.to_string()),
                ("offset", offset.to_string()),
                ("order[latestUploadedChapter]", "desc".to_string()),
                ("includes[]", "cover_art".to_string()),
                ("contentRating[]", "safe".to_string()),
                ("contentRating[]", "suggestive".to_string()),
            ]);

        for l in langs {
            req = req.query(&[("availableTranslatedLanguage[]", l.as_str())]);
        }

        let res = req.send().await.map_err(|e| e.to_string())?;
        if !res.status().is_success() {
            return Err(format!("MangaDex HTTP {}", res.status()));
        }
        let body: MdListResponse<MdManga> = res.json().await.map_err(|e| e.to_string())?;
        Ok(body.data.into_iter().map(to_summary).collect())
    }

    async fn search(
        &self,
        query: &str,
        page: u32,
        langs: &[String],
    ) -> Result<Vec<MangaSummary>, String> {
        let offset = page.saturating_sub(1) * PAGE_SIZE;
        let mut req = self
            .client
            .get(format!("{API_BASE}/manga"))
            .header("User-Agent", "KomikReader/1.0")
            .query(&[
                ("title", query.to_string()),
                ("limit", PAGE_SIZE.to_string()),
                ("offset", offset.to_string()),
                ("order[relevance]", "desc".to_string()),
                ("includes[]", "cover_art".to_string()),
                ("contentRating[]", "safe".to_string()),
                ("contentRating[]", "suggestive".to_string()),
            ]);

        for l in langs {
            req = req.query(&[("availableTranslatedLanguage[]", l.as_str())]);
        }

        let res = req.send().await.map_err(|e| e.to_string())?;
        if !res.status().is_success() {
            return Err(format!("MangaDex HTTP {}", res.status()));
        }
        let body: MdListResponse<MdManga> = res.json().await.map_err(|e| e.to_string())?;
        Ok(body.data.into_iter().map(to_summary).collect())
    }

    async fn get_manga_details(
        &self,
        manga_id: &str,
        langs: &[String],
    ) -> Result<MangaDetail, String> {
        let manga_url = format!("{API_BASE}/manga/{manga_id}");
        let feed_url = format!("{API_BASE}/manga/{manga_id}/feed");

        let manga_req = self
            .client
            .get(&manga_url)
            .header("User-Agent", "KomikReader/1.0")
            .query(&[
                ("includes[]", "cover_art"),
                ("includes[]", "author"),
                ("includes[]", "artist"),
            ])
            .send();

        let mut feed_builder = self
            .client
            .get(&feed_url)
            .header("User-Agent", "KomikReader/1.0")
            .query(&[
                ("limit", "100"),
                ("order[chapter]", "desc"),
                ("contentRating[]", "safe"),
                ("contentRating[]", "suggestive"),
            ]);

        let active_langs: Vec<&str> = if langs.is_empty() {
            vec!["en", "id"]
        } else {
            langs.iter().map(|s| s.as_str()).collect()
        };
        for l in active_langs {
            feed_builder = feed_builder.query(&[("translatedLanguage[]", l)]);
        }

        let (manga_res, feed_res) = tokio::join!(manga_req, feed_builder.send());

        let manga_res = manga_res.map_err(|e| e.to_string())?;
        if !manga_res.status().is_success() {
            return Err(format!("MangaDex manga HTTP {}", manga_res.status()));
        }
        let manga_body: MdSingleResponse<MdManga> =
            manga_res.json().await.map_err(|e| e.to_string())?;

        let feed_res = feed_res.map_err(|e| e.to_string())?;
        if !feed_res.status().is_success() {
            return Err(format!("MangaDex feed HTTP {}", feed_res.status()));
        }
        let feed_body: MdListResponse<MdChapter> =
            feed_res.json().await.map_err(|e| e.to_string())?;

        let manga = manga_body.data;
        let cover_url = extract_cover(&manga, "512");
        let author = manga
            .relationships
            .iter()
            .find(|r| r.rel_type == "author")
            .and_then(|r| r.attributes.as_ref())
            .and_then(|a| a.get("name"))
            .and_then(|v| v.as_str())
            .map(|s| s.to_string());

        let genres: Vec<String> = manga
            .attributes
            .tags
            .iter()
            .filter_map(|t| t.attributes.as_ref())
            .map(|a| pick_localized(&a.name, ""))
            .filter(|s| !s.is_empty())
            .collect();

        let mut seen = HashSet::new();
        let mut chapters = Vec::new();
        for ch in feed_body.data {
            if ch.attributes.pages.unwrap_or(0) == 0 {
                continue;
            }
            let num = ch.attributes.chapter.unwrap_or_else(|| "0".to_string());
            let lang = ch
                .attributes
                .translated_language
                .unwrap_or_else(|| "en".to_string());
            let key = format!("{num}-{lang}");
            if !seen.insert(key) {
                continue;
            }
            chapters.push(ChapterSummary {
                id: ch.id,
                number: num,
                title: ch.attributes.title,
                released_at: ch
                    .attributes
                    .publish_at
                    .map(|p| p.chars().take(10).collect()),
                lang: Some(lang),
            });
        }

        Ok(MangaDetail {
            id: manga.id,
            source_id: "mangadex".to_string(),
            source_name: "MangaDex".to_string(),
            title: pick_localized(&manga.attributes.title, "Untitled"),
            cover_url,
            manga_type: map_type(manga.attributes.original_language.as_deref()),
            status: manga.attributes.status,
            author,
            description: pick_localized(
                &manga.attributes.description,
                "No synopsis available.",
            ),
            genres,
            chapters,
        })
    }

    async fn get_chapter_pages(
        &self,
        chapter_id: &str,
        manga_id: Option<&str>,
    ) -> Result<ChapterPages, String> {
        let at_home_req = self
            .client
            .get(format!("{API_BASE}/at-home/server/{chapter_id}"))
            .header("User-Agent", "KomikReader/1.0")
            .send();

        let meta_req = self
            .client
            .get(format!("{API_BASE}/chapter/{chapter_id}"))
            .header("User-Agent", "KomikReader/1.0")
            .send();

        let (at_home_res, meta_res) = tokio::join!(at_home_req, meta_req);

        let at_home_res = at_home_res.map_err(|e| e.to_string())?;
        if !at_home_res.status().is_success() {
            return Err(format!("MangaDex at-home HTTP {}", at_home_res.status()));
        }
        let at_home: MdAtHome = at_home_res.json().await.map_err(|e| e.to_string())?;

        let meta_res = meta_res.map_err(|e| e.to_string())?;
        let meta: MdSingleResponse<MdChapter> = meta_res.json().await.map_err(|e| e.to_string())?;

        let resolved_manga_id = manga_id
            .map(|s| s.to_string())
            .or_else(|| {
                meta.data
                    .relationships
                    .iter()
                    .find(|r| r.rel_type == "manga")
                    .map(|r| r.id.clone())
            })
            .unwrap_or_default();

        let pages = at_home
            .chapter
            .data
            .into_iter()
            .map(|f| format!("{}/data/{}/{}", at_home.base_url, at_home.chapter.hash, f))
            .collect();

        let ch_num = meta.data.attributes.chapter.as_deref().unwrap_or("");
        let ch_title = meta.data.attributes.title.as_deref().unwrap_or("");
        let title = if !ch_num.is_empty() && !ch_title.is_empty() {
            format!("Chapter {ch_num} - {ch_title}")
        } else if !ch_num.is_empty() {
            format!("Chapter {ch_num}")
        } else if !ch_title.is_empty() {
            ch_title.to_string()
        } else {
            "Chapter".to_string()
        };

        Ok(ChapterPages {
            chapter_id: chapter_id.to_string(),
            manga_id: resolved_manga_id,
            source_id: "mangadex".to_string(),
            title,
            pages,
            prev_chapter_id: None,
            next_chapter_id: None,
        })
    }
}
