use async_trait::async_trait;
use scraper::{Html, Selector};
use std::collections::HashSet;

use crate::compare::parse_chapter_number;
use crate::models::{
    ChapterPages, ChapterSummary, MangaDetail, MangaSummary, MangaType, SourceInfo,
};
use crate::sources::MangaSource;

const BASE_URL: &str = "https://komiku.id";
const API_URL: &str = "https://api.komiku.id";
const UA: &str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36";

pub struct KomikuSource {
    client: reqwest::Client,
}

impl KomikuSource {
    pub fn new(client: reqwest::Client) -> Self {
        Self { client }
    }

    async fn fetch_html(&self, url: &str) -> Result<String, String> {
        let res = self
            .client
            .get(url)
            .header("User-Agent", UA)
            .header("Referer", format!("{BASE_URL}/"))
            .header("Accept-Language", "id-ID,id;q=0.9,en;q=0.8")
            .send()
            .await
            .map_err(|e| e.to_string())?;

        if !res.status().is_success() {
            return Err(format!("Komiku HTTP {}", res.status()));
        }
        res.text().await.map_err(|e| e.to_string())
    }
}

fn normalize_url(url: &str) -> String {
    if url.starts_with("//") {
        format!("https:{url}")
    } else if url.starts_with('/') {
        format!("{BASE_URL}{url}")
    } else {
        url.to_string()
    }
}

fn extract_slug(href: &str) -> String {
    let trimmed = href.trim();
    let without_host = if let Some(idx) = trimmed.find("://") {
        let rest = &trimmed[idx + 3..];
        if let Some(slash) = rest.find('/') {
            &rest[slash..]
        } else {
            ""
        }
    } else {
        trimmed
    };

    without_host
        .trim_start_matches('/')
        .trim_start_matches("manga/")
        .trim_start_matches("ch/")
        .trim_end_matches('/')
        .to_string()
}

fn parse_type(text: &str) -> MangaType {
    let lower = text.to_lowercase();
    if lower.contains("manhwa") {
        MangaType::Manhwa
    } else if lower.contains("manhua") {
        MangaType::Manhua
    } else if lower.contains("manga") {
        MangaType::Manga
    } else {
        MangaType::Unknown
    }
}

fn parse_cards(html: &str) -> Vec<MangaSummary> {
    let doc = Html::parse_document(html);
    let card_sel = Selector::parse(".bge").unwrap();
    let link_sel = Selector::parse(".kan a, .bgei a, a").unwrap();
    let title_sel = Selector::parse(".kan h3, h3, h4").unwrap();
    let img_sel = Selector::parse(".bgei img, img").unwrap();
    let type_sel = Selector::parse(".tpe1_inf b, .tpe1_inf").unwrap();
    let ch_sel = Selector::parse(".new1 a, .up, .kan span").unwrap();

    let mut results = Vec::new();
    let mut seen = HashSet::new();

    for card in doc.select(&card_sel) {
        let href = card
            .select(&link_sel)
            .next()
            .and_then(|el| el.value().attr("href"))
            .unwrap_or("");
        let id = extract_slug(href);
        if id.is_empty() || !seen.insert(id.clone()) {
            continue;
        }

        let title = card
            .select(&title_sel)
            .next()
            .map(|el| el.text().collect::<String>().trim().to_string())
            .unwrap_or_default();
        if title.is_empty() {
            continue;
        }

        let cover_url = card
            .select(&img_sel)
            .next()
            .and_then(|img| img.value().attr("data-src").or_else(|| img.value().attr("src")))
            .map(normalize_url)
            .unwrap_or_default();

        let type_text = card
            .select(&type_sel)
            .next()
            .map(|el| el.text().collect::<String>())
            .unwrap_or_default();

        let latest_ch = card
            .select(&ch_sel)
            .last()
            .map(|el| el.text().collect::<String>().trim().to_string())
            .filter(|s| !s.is_empty());

        let chapter_number = parse_chapter_number(latest_ch.as_deref());

        results.push(MangaSummary {
            id,
            source_id: "komiku".to_string(),
            source_name: "Komiku".to_string(),
            title,
            cover_url,
            latest_chapter: latest_ch,
            chapter_number,
            manga_type: parse_type(&type_text),
            status: None,
            langs: vec!["id".to_string()],
            alternatives: vec![],
        });
    }

    results
}

#[async_trait]
impl MangaSource for KomikuSource {
    fn info(&self) -> SourceInfo {
        SourceInfo {
            id: "komiku".to_string(),
            name: "Komiku".to_string(),
            base_url: BASE_URL.to_string(),
            langs: vec!["id".to_string()],
            description: "Komiku.id Indonesian manga, manhwa & manhua".to_string(),
            enabled: true,
        }
    }

    fn image_headers(&self) -> Vec<(&'static str, &'static str)> {
        vec![("Referer", "https://komiku.id/"), ("User-Agent", UA)]
    }

    async fn get_latest(&self, page: u32, _langs: &[String]) -> Result<Vec<MangaSummary>, String> {
        let api_url = if page <= 1 {
            format!("{API_URL}/manga/")
        } else {
            format!("{API_URL}/manga/page/{page}/")
        };

        if let Ok(html) = self.fetch_html(&api_url).await {
            let cards = parse_cards(&html);
            if !cards.is_empty() {
                return Ok(cards);
            }
        }

        let fallback = if page <= 1 {
            format!("{BASE_URL}/pustaka/")
        } else {
            format!("{BASE_URL}/pustaka/page/{page}/")
        };
        let html = self.fetch_html(&fallback).await?;
        Ok(parse_cards(&html))
    }

    async fn search(
        &self,
        query: &str,
        _page: u32,
        _langs: &[String],
    ) -> Result<Vec<MangaSummary>, String> {
        let encoded: String = url::form_urlencoded::byte_serialize(query.as_bytes()).collect();
        let url = format!("{API_URL}/?post_type=manga&s={encoded}");
        let html = self.fetch_html(&url).await?;
        Ok(parse_cards(&html))
    }

    async fn get_manga_details(
        &self,
        manga_id: &str,
        _langs: &[String],
    ) -> Result<MangaDetail, String> {
        let clean = manga_id.trim_matches('/');
        let html = self.fetch_html(&format!("{BASE_URL}/manga/{clean}/")).await?;
        let doc = Html::parse_document(&html);

        let title = Selector::parse("#Judul h1, h1")
            .ok()
            .and_then(|s| doc.select(&s).next())
            .map(|el| el.text().collect::<String>().trim().to_string())
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| clean.to_string());

        let cover_url = Selector::parse(".ims img")
            .ok()
            .and_then(|s| doc.select(&s).next())
            .and_then(|img| img.value().attr("data-src").or_else(|| img.value().attr("src")))
            .map(normalize_url)
            .unwrap_or_default();

        let description = Selector::parse(".desc, #Sinopsis p")
            .ok()
            .and_then(|s| doc.select(&s).next())
            .map(|el| el.text().collect::<String>().trim().to_string())
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| "Tidak ada sinopsis.".to_string());

        let mut author = None;
        let mut status = None;
        let mut manga_type = MangaType::Unknown;

        if let (Ok(row_sel), Ok(td_sel)) = (
            Selector::parse(".inftable tr"),
            Selector::parse("td"),
        ) {
            for row in doc.select(&row_sel) {
                let cells: Vec<String> = row
                    .select(&td_sel)
                    .map(|c| c.text().collect::<String>().trim().to_string())
                    .collect();
                if cells.len() >= 2 {
                    let label = cells[0].to_lowercase();
                    let val = cells[1].clone();
                    if label.contains("pengarang") || label.contains("author") {
                        author = Some(val);
                    } else if label.contains("status") {
                        status = Some(val);
                    } else if label.contains("jenis") {
                        manga_type = parse_type(&val);
                    }
                }
            }
        }

        let genres = Selector::parse("ul.genre li a, .genre a")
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
        if let (Ok(row_sel), Ok(link_sel), Ok(date_sel)) = (
            Selector::parse("#Daftar_Chapter tr, table.Daftar_Chapter tr"),
            Selector::parse("td.judulseries a, a"),
            Selector::parse("td.tanggalseries"),
        ) {
            for row in doc.select(&row_sel) {
                let link = match row.select(&link_sel).next() {
                    Some(l) => l,
                    None => continue,
                };
                let href = match link.value().attr("href") {
                    Some(h) => h,
                    None => continue,
                };
                let ch_id = extract_slug(href);
                if ch_id.is_empty() || !seen.insert(ch_id.clone()) {
                    continue;
                }
                let raw_title = link.text().collect::<String>().trim().to_string();
                let num = parse_chapter_number(Some(&raw_title));
                let number = if num > 0.0 {
                    if num.fract() == 0.0 {
                        format!("{}", num as i64)
                    } else {
                        num.to_string()
                    }
                } else {
                    raw_title.clone()
                };
                let released_at = row
                    .select(&date_sel)
                    .next()
                    .map(|el| el.text().collect::<String>().trim().to_string())
                    .filter(|s| !s.is_empty());

                chapters.push(ChapterSummary {
                    id: ch_id,
                    number,
                    title: Some(raw_title),
                    released_at,
                    lang: Some("id".to_string()),
                });
            }
        }

        Ok(MangaDetail {
            id: clean.to_string(),
            source_id: "komiku".to_string(),
            source_name: "Komiku".to_string(),
            title,
            cover_url,
            manga_type,
            status,
            author,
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
        let clean_ch = chapter_id.trim_matches('/');
        let html = self.fetch_html(&format!("{BASE_URL}/{clean_ch}/")).await?;
        let doc = Html::parse_document(&html);

        let title = Selector::parse("#Judul h1, h1")
            .ok()
            .and_then(|s| doc.select(&s).next())
            .map(|el| el.text().collect::<String>().trim().to_string())
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| clean_ch.to_string());

        let pages = Selector::parse("#Baca_Komik img")
            .ok()
            .map(|sel| {
                doc.select(&sel)
                    .filter_map(|img| {
                        img.value()
                            .attr("data-src")
                            .or_else(|| img.value().attr("src"))
                            .map(normalize_url)
                    })
                    .filter(|u| !u.is_empty() && !u.contains("loading"))
                    .collect()
            })
            .unwrap_or_default();

        let prev_chapter_id = Selector::parse("a[aria-label=\"Prev\"], .nxpr a.prev")
            .ok()
            .and_then(|s| doc.select(&s).next())
            .and_then(|a| a.value().attr("href"))
            .map(extract_slug)
            .filter(|s| !s.is_empty());

        let next_chapter_id = Selector::parse("a[aria-label=\"Next\"], .nxpr a.next")
            .ok()
            .and_then(|s| doc.select(&s).next())
            .and_then(|a| a.value().attr("href"))
            .map(extract_slug)
            .filter(|s| !s.is_empty());

        let resolved_manga = manga_id
            .map(|s| s.to_string())
            .or_else(|| {
                Selector::parse("#Judul a[href*=\"/manga/\"]")
                    .ok()
                    .and_then(|s| doc.select(&s).next())
                    .and_then(|a| a.value().attr("href"))
                    .map(extract_slug)
            })
            .unwrap_or_default();

        Ok(ChapterPages {
            chapter_id: clean_ch.to_string(),
            manga_id: resolved_manga,
            source_id: "komiku".to_string(),
            title,
            pages,
            prev_chapter_id,
            next_chapter_id,
        })
    }
}
