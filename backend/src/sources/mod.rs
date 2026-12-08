pub mod custom;
pub mod komiku;
pub mod mangadex;

use async_trait::async_trait;
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::{Arc, RwLock};

use crate::models::{ChapterPages, MangaDetail, MangaSummary, SourceInfo};
use crate::sources::custom::{builtin_catalog, CustomSiteSource, CustomSourceConfig};

#[async_trait]
pub trait MangaSource: Send + Sync {
    fn info(&self) -> SourceInfo;

    /// Headers required when proxying images from this source.
    fn image_headers(&self) -> Vec<(&'static str, &'static str)> {
        vec![("User-Agent", "KomikReader/1.0")]
    }

    async fn get_latest(&self, page: u32, langs: &[String]) -> Result<Vec<MangaSummary>, String>;

    async fn search(
        &self,
        query: &str,
        page: u32,
        langs: &[String],
    ) -> Result<Vec<MangaSummary>, String>;

    async fn get_manga_details(
        &self,
        manga_id: &str,
        langs: &[String],
    ) -> Result<MangaDetail, String>;

    async fn get_chapter_pages(
        &self,
        chapter_id: &str,
        manga_id: Option<&str>,
    ) -> Result<ChapterPages, String>;
}

pub struct SourceRegistry {
    client: reqwest::Client,
    builtin: Vec<Arc<dyn MangaSource>>,
    custom_configs: RwLock<Vec<CustomSourceConfig>>,
    by_id: RwLock<HashMap<String, Arc<dyn MangaSource>>>,
    storage_path: PathBuf,
}

impl SourceRegistry {
    pub fn new(client: reqwest::Client) -> Self {
        let builtin: Vec<Arc<dyn MangaSource>> = vec![
            Arc::new(mangadex::MangaDexSource::new(client.clone())),
            Arc::new(komiku::KomikuSource::new(client.clone())),
        ];

        let storage_path = PathBuf::from("custom_sources.json");
        let saved: Vec<CustomSourceConfig> = std::fs::read_to_string(&storage_path)
            .ok()
            .and_then(|raw| serde_json::from_str(&raw).ok())
            .unwrap_or_default();

        let mut by_id = HashMap::new();
        for src in &builtin {
            by_id.insert(src.info().id, Arc::clone(src));
        }
        for cfg in &saved {
            let src: Arc<dyn MangaSource> =
                Arc::new(CustomSiteSource::new(cfg.clone(), client.clone()));
            by_id.insert(cfg.id.clone(), src);
        }

        Self {
            client,
            builtin,
            custom_configs: RwLock::new(saved),
            by_id: RwLock::new(by_id),
            storage_path,
        }
    }

    pub fn get(&self, id: &str) -> Option<Arc<dyn MangaSource>> {
        self.by_id.read().unwrap().get(id).cloned()
    }

    pub fn list_infos(&self) -> Vec<SourceInfo> {
        let mut infos: Vec<SourceInfo> = self.builtin.iter().map(|s| s.info()).collect();
        let customs = self.custom_configs.read().unwrap();
        let map = self.by_id.read().unwrap();
        for cfg in customs.iter() {
            if let Some(src) = map.get(&cfg.id) {
                infos.push(src.info());
            }
        }
        infos
    }

    pub fn catalog(&self) -> Vec<(CustomSourceConfig, bool)> {
        let map = self.by_id.read().unwrap();
        builtin_catalog()
            .into_iter()
            .map(|cfg| {
                let installed = map.contains_key(&cfg.id);
                (cfg, installed)
            })
            .collect()
    }

    pub fn install_custom(&self, cfg: CustomSourceConfig) -> SourceInfo {
        let src: Arc<dyn MangaSource> =
            Arc::new(CustomSiteSource::new(cfg.clone(), self.client.clone()));
        let info = src.info();

        {
            let mut map = self.by_id.write().unwrap();
            map.insert(cfg.id.clone(), src);
        }
        {
            let mut customs = self.custom_configs.write().unwrap();
            customs.retain(|c| c.id != cfg.id);
            customs.push(cfg);
            if let Ok(json) = serde_json::to_string_pretty(&*customs) {
                let _ = std::fs::write(&self.storage_path, json);
            }
        }

        info
    }

    pub fn remove_custom(&self, id: &str) -> bool {
        if self.builtin.iter().any(|s| s.info().id == id) {
            return false;
        }
        let removed = self.by_id.write().unwrap().remove(id).is_some();
        if removed {
            let mut customs = self.custom_configs.write().unwrap();
            customs.retain(|c| c.id != id);
            if let Ok(json) = serde_json::to_string_pretty(&*customs) {
                let _ = std::fs::write(&self.storage_path, json);
            }
        }
        removed
    }

    /// Return enabled sources that support at least one of the requested languages.
    /// If `langs` is empty, all enabled sources are returned.
    pub fn enabled_for_langs(&self, langs: &[String]) -> Vec<Arc<dyn MangaSource>> {
        let map = self.by_id.read().unwrap();
        map.values()
            .filter(|s| {
                let info = s.info();
                if !info.enabled {
                    return false;
                }
                if langs.is_empty() {
                    return true;
                }
                info.langs
                    .iter()
                    .any(|sl| langs.iter().any(|ul| ul.eq_ignore_ascii_case(sl)))
            })
            .cloned()
            .collect()
    }
}
