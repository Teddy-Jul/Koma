mod compare;
mod models;
mod notifications;
mod proxy;
mod security;
mod sources;

use std::sync::Arc;
use std::time::Duration;

use axum::{
    extract::{Path, Query, State},
    http::StatusCode,
    routing::{delete, get, post},
    Json, Router,
};
use futures_util::future::join_all;
use moka::future::Cache;
use serde::{Deserialize, Serialize};
use tower_http::cors::{Any, CorsLayer};

use crate::compare::merge_and_compare;
use crate::models::{ChapterPages, MangaDetail, MangaSummary, SourceError, SourceInfo};
use crate::security::{validate_external_url, CircuitBreaker};
use crate::sources::custom::{builtin_catalog, detect_preset, CustomSourceConfig};
use crate::sources::SourceRegistry;

#[derive(Clone)]
pub struct AppState {
    pub client: reqwest::Client,
    pub registry: Arc<SourceRegistry>,
    pub breaker: Arc<CircuitBreaker>,
    pub list_cache: Cache<String, Vec<MangaSummary>>,
    pub detail_cache: Cache<String, MangaDetail>,
    pub pages_cache: Cache<String, ChapterPages>,
    pub subscriptions: Arc<notifications::SubscriptionStore>,
}

#[derive(Serialize)]
struct SourcesResponse {
    sources: Vec<SourceStatusInfo>,
}

#[derive(Serialize)]
struct SourceStatusInfo {
    #[serde(flatten)]
    info: SourceInfo,
    paused_reason: Option<String>,
}

#[derive(Deserialize)]
struct MangaListQuery {
    source: Option<String>,
    q: Option<String>,
    page: Option<u32>,
    langs: Option<String>,
    compare: Option<bool>,
}

#[derive(Serialize)]
struct MangaListResponse {
    items: Vec<MangaSummary>,
    errors: Vec<SourceError>,
}

#[derive(Deserialize)]
struct LangQuery {
    langs: Option<String>,
}

#[derive(Serialize)]
struct MangaDetailResponse {
    manga: MangaDetail,
}

#[derive(Deserialize)]
struct ChapterQuery {
    manga_id: Option<String>,
}

#[derive(Serialize)]
struct ChapterPagesResponse {
    chapter: ChapterPages,
}

fn parse_langs(raw: Option<&str>) -> Vec<String> {
    raw.unwrap_or("")
        .split(',')
        .map(|s| s.trim().to_lowercase())
        .filter(|s| !s.is_empty())
        .collect()
}

async fn get_sources(State(state): State<AppState>) -> Json<SourcesResponse> {
    let sources = state
        .registry
        .list_infos()
        .into_iter()
        .map(|info| {
            let paused_reason = state.breaker.is_tripped(&info.id);
            SourceStatusInfo { info, paused_reason }
        })
        .collect();
    Json(SourcesResponse { sources })
}

async fn get_manga_list(
    State(state): State<AppState>,
    Query(params): Query<MangaListQuery>,
) -> Result<Json<MangaListResponse>, (StatusCode, String)> {
    let source_id = params.source.as_deref().unwrap_or("all");
    let query = params.q.as_deref().unwrap_or("").trim().to_string();
    let page = params.page.unwrap_or(1).max(1);
    let langs = parse_langs(params.langs.as_deref());
    let should_compare = params.compare.unwrap_or(true);

    if source_id != "all" {
        let source = state
            .registry
            .get(source_id)
            .ok_or_else(|| (StatusCode::NOT_FOUND, format!("Unknown source: {source_id}")))?;

        if let Some(reason) = state.breaker.is_tripped(source_id) {
            return Ok(Json(MangaListResponse {
                items: vec![],
                errors: vec![SourceError {
                    source_id: source_id.to_string(),
                    message: format!("Paused for safety: {reason}"),
                }],
            }));
        }

        let cache_key = format!("list:{source_id}:{query}:{page}:{}", langs.join(","));
        if let Some(cached) = state.list_cache.get(&cache_key).await {
            return Ok(Json(MangaListResponse {
                items: cached,
                errors: vec![],
            }));
        }

        let res = if query.is_empty() {
            source.get_latest(page, &langs).await
        } else {
            source.search(&query, page, &langs).await
        };

        return match res {
            Ok(items) => {
                state.breaker.record_success(source_id);
                state.list_cache.insert(cache_key, items.clone()).await;
                Ok(Json(MangaListResponse {
                    items,
                    errors: vec![],
                }))
            }
            Err(message) => {
                state.breaker.record_failure(source_id, &message);
                Ok(Json(MangaListResponse {
                    items: vec![],
                    errors: vec![SourceError {
                        source_id: source_id.to_string(),
                        message,
                    }],
                }))
            }
        };
    }

    // Combined mode across all enabled sources matching the user's languages
    let sources = state.registry.enabled_for_langs(&langs);
    let tasks = sources.iter().map(|src| {
        let q = query.clone();
        let l = langs.clone();
        let cache = state.list_cache.clone();
        let breaker = Arc::clone(&state.breaker);
        async move {
            let src_id = src.info().id;
            if let Some(reason) = breaker.is_tripped(&src_id) {
                return (src_id, Err(format!("Paused for safety: {reason}")));
            }
            let cache_key = format!("list:{src_id}:{q}:{page}:{}", l.join(","));
            if let Some(cached) = cache.get(&cache_key).await {
                return (src_id, Ok(cached));
            }
            let res = if q.is_empty() {
                src.get_latest(page, &l).await
            } else {
                src.search(&q, page, &l).await
            };
            match &res {
                Ok(items) => {
                    breaker.record_success(&src_id);
                    cache.insert(cache_key, items.clone()).await;
                }
                Err(msg) => {
                    breaker.record_failure(&src_id, msg);
                }
            }
            (src_id, res)
        }
    });

    let settled = join_all(tasks).await;
    let mut all_items = Vec::new();
    let mut errors = Vec::new();

    for (src_id, res) in settled {
        match res {
            Ok(items) => all_items.extend(items),
            Err(message) => errors.push(SourceError {
                source_id: src_id,
                message,
            }),
        }
    }

    let final_items = if should_compare {
        merge_and_compare(all_items)
    } else {
        all_items
    };

    Ok(Json(MangaListResponse {
        items: final_items,
        errors,
    }))
}

async fn get_manga_detail(
    State(state): State<AppState>,
    Path((source_id, manga_id)): Path<(String, String)>,
    Query(params): Query<LangQuery>,
) -> Result<Json<MangaDetailResponse>, (StatusCode, String)> {
    let source = state
        .registry
        .get(&source_id)
        .ok_or_else(|| (StatusCode::NOT_FOUND, format!("Unknown source: {source_id}")))?;

    if let Some(reason) = state.breaker.is_tripped(&source_id) {
        return Err((
            StatusCode::SERVICE_UNAVAILABLE,
            format!("Source paused for safety: {reason}"),
        ));
    }

    let langs = parse_langs(params.langs.as_deref());
    let cache_key = format!("detail:{source_id}:{manga_id}:{}", langs.join(","));
    if let Some(cached) = state.detail_cache.get(&cache_key).await {
        return Ok(Json(MangaDetailResponse { manga: cached }));
    }

    match source.get_manga_details(&manga_id, &langs).await {
        Ok(manga) => {
            state.breaker.record_success(&source_id);
            state.detail_cache.insert(cache_key, manga.clone()).await;
            Ok(Json(MangaDetailResponse { manga }))
        }
        Err(e) => {
            state.breaker.record_failure(&source_id, &e);
            Err((StatusCode::BAD_GATEWAY, e))
        }
    }
}

async fn get_chapter_pages(
    State(state): State<AppState>,
    Path((source_id, chapter_id)): Path<(String, String)>,
    Query(params): Query<ChapterQuery>,
) -> Result<Json<ChapterPagesResponse>, (StatusCode, String)> {
    let source = state
        .registry
        .get(&source_id)
        .ok_or_else(|| (StatusCode::NOT_FOUND, format!("Unknown source: {source_id}")))?;

    if let Some(reason) = state.breaker.is_tripped(&source_id) {
        return Err((
            StatusCode::SERVICE_UNAVAILABLE,
            format!("Source paused for safety: {reason}"),
        ));
    }

    let cache_key = format!("pages:{source_id}:{chapter_id}");
    if let Some(cached) = state.pages_cache.get(&cache_key).await {
        return Ok(Json(ChapterPagesResponse { chapter: cached }));
    }

    match source
        .get_chapter_pages(&chapter_id, params.manga_id.as_deref())
        .await
    {
        Ok(chapter) => {
            state.breaker.record_success(&source_id);
            state.pages_cache.insert(cache_key, chapter.clone()).await;
            Ok(Json(ChapterPagesResponse { chapter }))
        }
        Err(e) => {
            state.breaker.record_failure(&source_id, &e);
            Err((StatusCode::BAD_GATEWAY, e))
        }
    }
}

#[derive(Serialize)]
struct CatalogItem {
    #[serde(flatten)]
    config: CustomSourceConfig,
    installed: bool,
}

#[derive(Serialize)]
struct CatalogResponse {
    catalog: Vec<CatalogItem>,
}

#[derive(Deserialize)]
struct InstallCatalogReq {
    id: String,
}

#[derive(Deserialize)]
struct AddCustomUrlReq {
    url: String,
    name: Option<String>,
    langs: Option<Vec<String>>,
}

async fn get_catalog(State(state): State<AppState>) -> Json<CatalogResponse> {
    let catalog = state
        .registry
        .catalog()
        .into_iter()
        .map(|(config, installed)| CatalogItem { config, installed })
        .collect();
    Json(CatalogResponse { catalog })
}

async fn install_from_catalog(
    State(state): State<AppState>,
    Json(req): Json<InstallCatalogReq>,
) -> Result<Json<SourceInfo>, (StatusCode, String)> {
    let cfg = builtin_catalog()
        .into_iter()
        .find(|c| c.id == req.id)
        .ok_or_else(|| (StatusCode::NOT_FOUND, "Catalog source not found".to_string()))?;

    let info = state.registry.install_custom(cfg);
    Ok(Json(info))
}

async fn add_custom_url(
    State(state): State<AppState>,
    Json(req): Json<AddCustomUrlReq>,
) -> Result<Json<SourceInfo>, (StatusCode, String)> {
    let raw = if req.url.starts_with("http://") || req.url.starts_with("https://") {
        req.url.trim().to_string()
    } else {
        format!("https://{}", req.url.trim())
    };

    let parsed = validate_external_url(&raw).map_err(|e| (StatusCode::BAD_REQUEST, e))?;
    let host = parsed.host_str().unwrap_or("custom").to_string();
    let base_url = format!("{}://{}", parsed.scheme(), host);

    let html = state
        .client
        .get(&base_url)
        .header("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36")
        .send()
        .await
        .map_err(|e| (StatusCode::BAD_GATEWAY, format!("Could not reach site: {e}")))?
        .text()
        .await
        .unwrap_or_default();

    let preset = detect_preset(&html, &base_url);
    let id = host
        .replace("www.", "")
        .replace('.', "-")
        .to_ascii_lowercase();
    let name = req
        .name
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| host.replace("www.", ""));
    let langs = req
        .langs
        .filter(|l| !l.is_empty())
        .unwrap_or_else(|| vec!["id".to_string(), "en".to_string()]);

    let cfg = CustomSourceConfig {
        id,
        name,
        base_url,
        langs,
        description: format!("Custom site ({preset:?} layout)"),
        preset,
    };

    let info = state.registry.install_custom(cfg);
    Ok(Json(info))
}

async fn remove_source(
    State(state): State<AppState>,
    Path(id): Path<String>,
) -> Result<StatusCode, (StatusCode, String)> {
    if state.registry.remove_custom(&id) {
        Ok(StatusCode::NO_CONTENT)
    } else {
        Err((
            StatusCode::BAD_REQUEST,
            "Built-in sources cannot be removed or source not found".to_string(),
        ))
    }
}

#[tokio::main]
async fn main() {
    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(15))
        .redirect(reqwest::redirect::Policy::limited(3))
        .build()
        .expect("Failed to build HTTP client");

    let state = AppState {
        client: client.clone(),
        registry: Arc::new(SourceRegistry::new(client)),
        breaker: Arc::new(CircuitBreaker::new(3, Duration::from_secs(600))),
        list_cache: Cache::builder()
            .max_capacity(200)
            .time_to_live(Duration::from_secs(300))
            .build(),
        detail_cache: Cache::builder()
            .max_capacity(300)
            .time_to_live(Duration::from_secs(600))
            .build(),
        pages_cache: Cache::builder()
            .max_capacity(300)
            .time_to_live(Duration::from_secs(900))
            .build(),
        subscriptions: Arc::new(notifications::SubscriptionStore::new()),
    };

    let app = Router::new()
        .route("/health", get(|| async { Json(serde_json::json!({ "status": "ok" })) }))
        .route("/api/sources", get(get_sources))
        .route("/api/sources/catalog", get(get_catalog))
        .route("/api/sources/install", post(install_from_catalog))
        .route("/api/sources/custom", post(add_custom_url))
        .route("/api/sources/:id", delete(remove_source))
        .route("/api/manga", get(get_manga_list))
        .route("/api/manga/:source/:id", get(get_manga_detail))
        .route("/api/chapter/:source/:chapter_id", get(get_chapter_pages))
        .route("/api/proxy/image", get(proxy::proxy_image))
        .route("/api/subscriptions/sync", post(notifications::sync_subscriptions))
        .route("/api/subscriptions/status", get(notifications::subscription_status))
        .route("/api/subscriptions/blocked", get(notifications::get_blocked_urls))
        .route(
            "/api/cron/check-updates",
            get(notifications::cron_check_updates).post(notifications::cron_check_updates),
        )
        .layer(
            CorsLayer::new()
                .allow_origin(Any)
                .allow_methods(Any)
                .allow_headers(Any),
        )
        .with_state(state);

    let port = std::env::var("PORT").unwrap_or_else(|_| "3001".to_string());
    let addr = format!("0.0.0.0:{port}");
    println!("Koma Rust backend listening on http://{addr}");
    let listener = tokio::net::TcpListener::bind(&addr)
        .await
        .expect("Failed to bind port");
    axum::serve(listener, app).await.expect("Server error");
}
