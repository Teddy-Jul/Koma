use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub enum MangaType {
    Manga,
    Manhwa,
    Manhua,
    Unknown,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SourceMatch {
    pub source_id: String,
    pub source_name: String,
    pub manga_id: String,
    pub latest_chapter: Option<String>,
    pub chapter_number: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MangaSummary {
    pub id: String,
    pub source_id: String,
    pub source_name: String,
    pub title: String,
    pub cover_url: String,
    pub latest_chapter: Option<String>,
    pub chapter_number: f64,
    pub manga_type: MangaType,
    pub status: Option<String>,
    pub langs: Vec<String>,
    #[serde(default)]
    pub alternatives: Vec<SourceMatch>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ChapterSummary {
    pub id: String,
    pub number: String,
    pub title: Option<String>,
    pub released_at: Option<String>,
    pub lang: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MangaDetail {
    pub id: String,
    pub source_id: String,
    pub source_name: String,
    pub title: String,
    pub cover_url: String,
    pub manga_type: MangaType,
    pub status: Option<String>,
    pub author: Option<String>,
    pub description: String,
    pub genres: Vec<String>,
    pub chapters: Vec<ChapterSummary>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ChapterPages {
    pub chapter_id: String,
    pub manga_id: String,
    pub source_id: String,
    pub title: String,
    pub pages: Vec<String>,
    pub prev_chapter_id: Option<String>,
    pub next_chapter_id: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SourceInfo {
    pub id: String,
    pub name: String,
    pub base_url: String,
    pub langs: Vec<String>,
    pub description: String,
    pub enabled: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SourceError {
    pub source_id: String,
    pub message: String,
}
