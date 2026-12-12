use std::collections::HashMap;
use std::time::{SystemTime, UNIX_EPOCH};

use axum::{
    extract::{Query, State},
    http::{HeaderMap, StatusCode},
    Json,
};
use jsonwebtoken::{encode, Algorithm, EncodingKey, Header};
use scraper::{Html, Selector};
use serde::{Deserialize, Serialize};
use tokio::sync::RwLock;

use crate::security::validate_external_url;
use crate::AppState;

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct SubscriptionItem {
    pub source_id: String,
    pub manga_id: String,
    pub title: String,
    pub detail_url: String,
    pub last_chapter_number: f64,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct DeviceSubscription {
    pub device_id: String,
    #[serde(default)]
    pub notify_url: String,
    #[serde(default)]
    pub fcm_token: Option<String>,
    #[serde(default)]
    pub blocked_urls: Vec<String>,
    pub items: Vec<SubscriptionItem>,
}

#[derive(Deserialize)]
pub struct SyncSubscriptionsRequest {
    pub device_id: String,
    #[serde(default)]
    pub notify_url: String,
    #[serde(default)]
    pub fcm_token: Option<String>,
    pub items: Vec<SubscriptionItem>,
}

#[derive(Deserialize)]
pub struct BlockedQuery {
    pub device_id: String,
}

#[derive(Serialize)]
pub struct BlockedUrlsResponse {
    pub blocked_urls: Vec<String>,
}

#[derive(Serialize)]
pub struct SyncSubscriptionsResponse {
    pub synced: usize,
}

#[derive(Deserialize)]
pub struct CronQuery {
    pub secret: Option<String>,
}

#[derive(Serialize)]
pub struct CronItemResult {
    pub title: String,
    pub http_status: u16,
    pub extracted_chapter: Option<f64>,
    pub last_chapter: f64,
    pub notified: bool,
}

#[derive(Serialize)]
pub struct CronCheckResponse {
    pub checked: usize,
    pub notified: usize,
    pub details: Vec<CronItemResult>,
}

#[derive(Serialize)]
pub struct SubscriptionStatusResponse {
    pub devices: usize,
    pub total_items: usize,
    pub turso_configured: bool,
}

#[derive(Default)]
pub struct SubscriptionStore {
    devices: RwLock<HashMap<String, DeviceSubscription>>,
    fcm_access_cache: RwLock<Option<(String, u64)>>,
}

impl SubscriptionStore {
    pub fn new() -> Self {
        Self::default()
    }

    pub async fn upsert(&self, client: &reqwest::Client, mut sub: DeviceSubscription) {
        let has_fcm = sub
            .fcm_token
            .as_deref()
            .map(|s| !s.trim().is_empty())
            .unwrap_or(false);
        let remove = sub.items.is_empty() || (sub.notify_url.trim().is_empty() && !has_fcm);
        {
            let mut map = self.devices.write().await;
            if remove {
                map.remove(&sub.device_id);
            } else {
                if sub.blocked_urls.is_empty() {
                    if let Some(prev) = map.get(&sub.device_id) {
                        sub.blocked_urls = prev.blocked_urls.clone();
                    }
                }
                map.insert(sub.device_id.clone(), sub.clone());
            }
        }
        if remove {
            turso_delete_device(client, &sub.device_id).await;
        } else {
            turso_upsert_device(client, &sub).await;
        }
    }

    pub async fn snapshot(&self, client: &reqwest::Client) -> Vec<DeviceSubscription> {
        {
            let map = self.devices.read().await;
            if !map.is_empty() {
                return map.values().cloned().collect();
            }
        }
        let loaded = turso_load_all(client).await;
        if !loaded.is_empty() {
            let mut map = self.devices.write().await;
            for dev in &loaded {
                map.insert(dev.device_id.clone(), dev.clone());
            }
        }
        loaded
    }

    pub async fn update_chapter(
        &self,
        client: &reqwest::Client,
        device_id: &str,
        detail_url: &str,
        new_ch: f64,
    ) {
        let updated_dev = {
            let mut map = self.devices.write().await;
            if let Some(dev) = map.get_mut(device_id) {
                for item in &mut dev.items {
                    if item.detail_url == detail_url && new_ch > item.last_chapter_number {
                        item.last_chapter_number = new_ch;
                    }
                }
                Some(dev.clone())
            } else {
                None
            }
        };
        if let Some(dev) = updated_dev {
            turso_upsert_device(client, &dev).await;
        }
    }

    pub async fn set_blocked_urls(
        &self,
        client: &reqwest::Client,
        device_id: &str,
        blocked_urls: Vec<String>,
    ) {
        let updated_dev = {
            let mut map = self.devices.write().await;
            if let Some(dev) = map.get_mut(device_id) {
                if dev.blocked_urls != blocked_urls {
                    dev.blocked_urls = blocked_urls;
                    Some(dev.clone())
                } else {
                    None
                }
            } else {
                None
            }
        };
        if let Some(dev) = updated_dev {
            turso_upsert_device(client, &dev).await;
        }
    }
}

fn turso_config() -> Option<(String, String)> {
    let raw_url = std::env::var("TURSO_DATABASE_URL").ok()?;
    let token = std::env::var("TURSO_AUTH_TOKEN").ok()?;
    let url = raw_url
        .trim()
        .replace("libsql://", "https://")
        .trim_end_matches('/')
        .to_string();
    let token = token.trim().to_string();
    if url.is_empty() || token.is_empty() {
        None
    } else {
        Some((format!("{url}/v2/pipeline"), token))
    }
}

async fn turso_exec(
    client: &reqwest::Client,
    stmts: Vec<serde_json::Value>,
) -> Option<serde_json::Value> {
    let (endpoint, token) = turso_config()?;
    let mut requests: Vec<serde_json::Value> = stmts
        .into_iter()
        .map(|s| serde_json::json!({ "type": "execute", "stmt": s }))
        .collect();
    requests.push(serde_json::json!({ "type": "close" }));
    let res = client
        .post(&endpoint)
        .bearer_auth(token)
        .json(&serde_json::json!({ "requests": requests }))
        .send()
        .await
        .ok()?;
    if !res.status().is_success() {
        return None;
    }
    res.json::<serde_json::Value>().await.ok()
}

async fn turso_upsert_device(client: &reqwest::Client, sub: &DeviceSubscription) {
    let Ok(payload) = serde_json::to_string(sub) else {
        return;
    };
    turso_exec(
        client,
        vec![
            serde_json::json!({
                "sql": "CREATE TABLE IF NOT EXISTS koma_subscriptions (device_id TEXT PRIMARY KEY, payload TEXT NOT NULL)"
            }),
            serde_json::json!({
                "sql": "INSERT INTO koma_subscriptions (device_id, payload) VALUES (?, ?) ON CONFLICT(device_id) DO UPDATE SET payload = excluded.payload",
                "args": [
                    { "type": "text", "value": sub.device_id },
                    { "type": "text", "value": payload }
                ]
            }),
        ],
    )
    .await;
}

async fn turso_delete_device(client: &reqwest::Client, device_id: &str) {
    turso_exec(
        client,
        vec![serde_json::json!({
            "sql": "DELETE FROM koma_subscriptions WHERE device_id = ?",
            "args": [{ "type": "text", "value": device_id }]
        })],
    )
    .await;
}

async fn turso_load_all(client: &reqwest::Client) -> Vec<DeviceSubscription> {
    let Some(resp) = turso_exec(
        client,
        vec![
            serde_json::json!({
                "sql": "CREATE TABLE IF NOT EXISTS koma_subscriptions (device_id TEXT PRIMARY KEY, payload TEXT NOT NULL)"
            }),
            serde_json::json!({
                "sql": "SELECT payload FROM koma_subscriptions"
            }),
        ],
    )
    .await
    else {
        return Vec::new();
    };
    let mut out = Vec::new();
    if let Some(rows) = resp
        .get("results")
        .and_then(|r| r.get(1))
        .and_then(|r| r.get("response"))
        .and_then(|r| r.get("result"))
        .and_then(|r| r.get("rows"))
        .and_then(|r| r.as_array())
    {
        for row in rows {
            if let Some(raw) = row
                .get(0)
                .and_then(|c| c.get("value"))
                .and_then(|v| v.as_str())
            {
                if let Ok(dev) = serde_json::from_str::<DeviceSubscription>(raw) {
                    out.push(dev);
                }
            }
        }
    }
    out
}

pub async fn sync_subscriptions(
    State(state): State<AppState>,
    Json(req): Json<SyncSubscriptionsRequest>,
) -> Result<Json<SyncSubscriptionsResponse>, (StatusCode, String)> {
    let device_id = req.device_id.trim().to_string();
    let notify_url = req.notify_url.trim().to_string();
    if device_id.is_empty() || device_id.len() > 128 {
        return Err((StatusCode::BAD_REQUEST, "Invalid device_id".to_string()));
    }
    if !notify_url.is_empty() {
        validate_external_url(&notify_url)
            .map_err(|e| (StatusCode::BAD_REQUEST, format!("Invalid notify_url: {e}")))?;
    }
    let mut valid_items = Vec::with_capacity(req.items.len().min(200));
    for item in req.items.into_iter().take(200) {
        if validate_external_url(&item.detail_url).is_ok() {
            valid_items.push(item);
        }
    }
    let count = valid_items.len();
    let fcm_token = req
        .fcm_token
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());
    state
        .subscriptions
        .upsert(
            &state.client,
            DeviceSubscription {
                device_id,
                notify_url,
                fcm_token,
                blocked_urls: Vec::new(),
                items: valid_items,
            },
        )
        .await;

    Ok(Json(SyncSubscriptionsResponse { synced: count }))
}

fn extract_latest_chapter_number(html: &str) -> Option<f64> {
    let doc = Html::parse_document(html);
    let sel = Selector::parse(
        "a[href*='chapter'], a[href*='/ch-'], a[href*='-chapter-'], a[href*='episode_no='], a[href*='/episode']",
    )
    .ok()?;
    let mut max_ch: Option<f64> = None;
    for el in doc.select(&sel) {
        let text = el.text().collect::<Vec<_>>().join(" ");
        let href = el.value().attr("href").unwrap_or("");
        let mut num_opt = extract_first_number(&text);
        if num_opt.is_none() {
            num_opt = extract_chapter_from_href(href);
        }
        if let Some(n) = num_opt {
            if n > 0.0 && n < 100000.0 {
                max_ch = Some(max_ch.map_or(n, |cur| cur.max(n)));
            }
        }
    }
    if max_ch.is_some() {
        return max_ch;
    }

    // Fallback for JSON / SSR __NEXT_DATA__ payloads
    for marker in ["\"latestChapter\":", "\"latest_chapter\":", "\"lastChapter\":"] {
        if let Some(pos) = html.find(marker) {
            let tail = &html[pos + marker.len()..];
            let mut digits = String::new();
            for c in tail.chars().take(24) {
                if c.is_ascii_digit() || (c == '.' && !digits.is_empty() && !digits.contains('.')) {
                    digits.push(c);
                } else if !digits.is_empty() {
                    break;
                }
            }
            if let Ok(n) = digits.trim_end_matches('.').parse::<f64>() {
                if n > 0.0 && n < 100000.0 {
                    return Some(n);
                }
            }
        }
    }
    None
}

fn extract_first_number(raw: &str) -> Option<f64> {
    let lower = raw.to_lowercase();
    let idx = lower.find("chapter").or_else(|| lower.find("ch"))?;
    let tail = &raw[idx..];
    let mut digits = String::new();
    let mut started = false;
    for c in tail.chars() {
        if c.is_ascii_digit() || (started && c == '.' && !digits.contains('.')) {
            started = true;
            digits.push(c);
        } else if started {
            break;
        }
    }
    digits.trim_end_matches('.').parse::<f64>().ok()
}

fn extract_chapter_from_href(href: &str) -> Option<f64> {
    let lower = href.to_lowercase();
    for marker in ["episode_no=", "chapter-", "chapter/", "ch-", "ch/", "episode-", "episode/"] {
        if let Some(pos) = lower.find(marker) {
            let tail = &href[pos + marker.len()..];
            let mut digits = String::new();
            for c in tail.chars() {
                if c.is_ascii_digit() || (c == '.' && !digits.is_empty() && !digits.contains('.')) {
                    digits.push(c);
                } else {
                    break;
                }
            }
            if !digits.is_empty() {
                return digits.trim_end_matches('.').parse::<f64>().ok();
            }
        }
    }
    None
}

#[derive(Deserialize)]
struct ServiceAccountCreds {
    project_id: String,
    private_key: String,
    client_email: String,
    #[serde(default = "default_token_uri")]
    token_uri: String,
}

fn default_token_uri() -> String {
    "https://oauth2.googleapis.com/token".to_string()
}

#[derive(Serialize)]
struct JwtClaims<'a> {
    iss: &'a str,
    scope: &'a str,
    aud: &'a str,
    iat: u64,
    exp: u64,
}

async fn get_fcm_access_token(
    store: &SubscriptionStore,
    client: &reqwest::Client,
    creds: &ServiceAccountCreds,
) -> Option<String> {
    let now = SystemTime::now().duration_since(UNIX_EPOCH).ok()?.as_secs();
    {
        let cache = store.fcm_access_cache.read().await;
        if let Some((tok, exp)) = cache.as_ref() {
            if *exp > now + 120 {
                return Some(tok.clone());
            }
        }
    }
    let key = EncodingKey::from_rsa_pem(creds.private_key.as_bytes()).ok()?;
    let claims = JwtClaims {
        iss: &creds.client_email,
        scope: "https://www.googleapis.com/auth/firebase.messaging",
        aud: &creds.token_uri,
        iat: now,
        exp: now + 3600,
    };
    let assertion = encode(&Header::new(Algorithm::RS256), &claims, &key).ok()?;
    let res = client
        .post(&creds.token_uri)
        .form(&[
            ("grant_type", "urn:ietf:params:oauth:grant-type:jwt-bearer"),
            ("assertion", assertion.as_str()),
        ])
        .send()
        .await
        .ok()?;
    if !res.status().is_success() {
        return None;
    }
    let json = res.json::<serde_json::Value>().await.ok()?;
    let token = json.get("access_token")?.as_str()?.to_string();
    let expires_in = json.get("expires_in").and_then(|v| v.as_u64()).unwrap_or(3600);
    let mut cache = store.fcm_access_cache.write().await;
    *cache = Some((token.clone(), now + expires_in));
    Some(token)
}

async fn send_fcm_notification(
    store: &SubscriptionStore,
    client: &reqwest::Client,
    fcm_token: &str,
    item: &SubscriptionItem,
    new_chapter: f64,
) -> bool {
    let Ok(raw_creds) = std::env::var("FCM_SERVICE_ACCOUNT_JSON") else {
        return false;
    };
    let Ok(creds) = serde_json::from_str::<ServiceAccountCreds>(raw_creds.trim()) else {
        return false;
    };
    let Some(access_token) = get_fcm_access_token(store, client, &creds).await else {
        return false;
    };
    let ch_label = if (new_chapter - new_chapter.round()).abs() < f64::EPSILON {
        format!("{}", new_chapter as i64)
    } else {
        format!("{new_chapter}")
    };
    let endpoint = format!(
        "https://fcm.googleapis.com/v1/projects/{}/messages:send",
        creds.project_id
    );
    let body = serde_json::json!({
        "message": {
            "token": fcm_token,
            "notification": {
                "title": format!("New Chapter: {}", item.title),
                "body": format!("Chapter {ch_label} is now available"),
            },
            "data": {
                "source_id": item.source_id,
                "manga_id": item.manga_id,
                "title": item.title,
                "chapter": ch_label,
            }
        }
    });
    client
        .post(&endpoint)
        .bearer_auth(access_token)
        .json(&body)
        .send()
        .await
        .map(|r| r.status().is_success())
        .unwrap_or(false)
}

pub async fn get_blocked_urls(
    State(state): State<AppState>,
    Query(query): Query<BlockedQuery>,
) -> Json<BlockedUrlsResponse> {
    let snapshot = state.subscriptions.snapshot(&state.client).await;
    let blocked_urls = snapshot
        .into_iter()
        .find(|d| d.device_id == query.device_id.trim())
        .map(|d| d.blocked_urls)
        .unwrap_or_default();
    Json(BlockedUrlsResponse { blocked_urls })
}

async fn send_push_notification(
    client: &reqwest::Client,
    notify_url: &str,
    title: &str,
    new_chapter: f64,
) -> bool {
    if validate_external_url(notify_url).is_err() {
        return false;
    }
    let ch_label = if (new_chapter - new_chapter.round()).abs() < f64::EPSILON {
        format!("{}", new_chapter as i64)
    } else {
        format!("{new_chapter}")
    };
    let msg = format!("{title} updated to Chapter {ch_label}");

    // ntfy.sh accepts plain-text POST with Title header; generic webhooks also accept JSON.
    let is_ntfy = notify_url.contains("ntfy.sh/");
    let req = if is_ntfy {
        client
            .post(notify_url)
            .header("Title", format!("New Chapter: {title}"))
            .header("Tags", "book")
            .body(msg)
    } else {
        client.post(notify_url).json(&serde_json::json!({
            "title": format!("New Chapter: {title}"),
            "body": msg,
            "chapter": ch_label,
        }))
    };
    req.send().await.map(|r| r.status().is_success()).unwrap_or(false)
}

pub async fn subscription_status(State(state): State<AppState>) -> Json<SubscriptionStatusResponse> {
    let snapshot = state.subscriptions.snapshot(&state.client).await;
    let devices = snapshot.len();
    let total_items = snapshot.iter().map(|d| d.items.len()).sum();
    Json(SubscriptionStatusResponse {
        devices,
        total_items,
        turso_configured: turso_config().is_some(),
    })
}

fn extract_first_source_url(html: &str, base_url: &str) -> Option<String> {
    let doc = Html::parse_document(html);
    let sel = Selector::parse("a[href*='/source/']").ok()?;
    let href = doc.select(&sel).next()?.value().attr("href")?.trim();
    if href.starts_with("http://") || href.starts_with("https://") {
        return Some(href.to_string());
    }
    let base = url::Url::parse(base_url).ok()?;
    base.join(href).ok().map(|u| u.to_string())
}

pub async fn cron_check_updates(
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(query): Query<CronQuery>,
) -> Result<Json<CronCheckResponse>, (StatusCode, String)> {
    if let Ok(expected) = std::env::var("CRON_SECRET") {
        let expected = expected.trim();
        if !expected.is_empty() {
            let hdr = headers
                .get("x-cron-secret")
                .and_then(|v| v.to_str().ok())
                .unwrap_or("");
            let q = query.secret.as_deref().unwrap_or("");
            if hdr != expected && q != expected {
                return Err((StatusCode::UNAUTHORIZED, "Invalid cron secret".to_string()));
            }
        }
    }

    let snapshot = state.subscriptions.snapshot(&state.client).await;
    let mut checked = 0usize;
    let mut notified = 0usize;
    let mut details = Vec::new();

    for dev in snapshot {
        let mut dev_blocked = Vec::new();
        for item in dev.items {
            if validate_external_url(&item.detail_url).is_err() {
                continue;
            }
            checked += 1;
            let Ok(res) = state
                .client
                .get(&item.detail_url)
                .header(
                    "User-Agent",
                    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36",
                )
                .header("Accept", "text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8")
                .header("Accept-Language", "id-ID,id;q=0.9,en-US;q=0.8,en;q=0.7")
                .send()
                .await
            else {
                details.push(CronItemResult {
                    title: item.title.clone(),
                    http_status: 0,
                    extracted_chapter: None,
                    last_chapter: item.last_chapter_number,
                    notified: false,
                });
                continue;
            };
            let status_code = res.status().as_u16();
            if status_code == 403 {
                dev_blocked.push(item.detail_url.clone());
            }
            if !res.status().is_success() {
                details.push(CronItemResult {
                    title: item.title.clone(),
                    http_status: status_code,
                    extracted_chapter: None,
                    last_chapter: item.last_chapter_number,
                    notified: false,
                });
                continue;
            }
            let Ok(html) = res.text().await else {
                continue;
            };
            let mut extracted = extract_latest_chapter_number(&html);
            if extracted.is_none() {
                if let Some(src_url) = extract_first_source_url(&html, &item.detail_url) {
                    if validate_external_url(&src_url).is_ok() {
                        if let Ok(r2) = state
                            .client
                            .get(&src_url)
                            .header("User-Agent", "Mozilla/5.0")
                            .send()
                            .await
                        {
                            if r2.status().is_success() {
                                if let Ok(h2) = r2.text().await {
                                    extracted = extract_latest_chapter_number(&h2);
                                }
                            }
                        }
                    }
                }
            }
            let mut did_notify = false;
            if let Some(latest) = extracted {
                if latest > item.last_chapter_number {
                    state
                        .subscriptions
                        .update_chapter(&state.client, &dev.device_id, &item.detail_url, latest)
                        .await;
                    let fcm_sent = if let Some(tok) = dev.fcm_token.as_deref() {
                        send_fcm_notification(&state.subscriptions, &state.client, tok, &item, latest)
                            .await
                    } else {
                        false
                    };
                    let url_sent = if !dev.notify_url.trim().is_empty() {
                        send_push_notification(&state.client, &dev.notify_url, &item.title, latest)
                            .await
                    } else {
                        false
                    };
                    if fcm_sent || url_sent {
                        notified += 1;
                        did_notify = true;
                    }
                }
            }
            println!(
                "[CRON] title={} status={} extracted={:?} last={} notified={}",
                item.title, status_code, extracted, item.last_chapter_number, did_notify
            );
            details.push(CronItemResult {
                title: item.title,
                http_status: status_code,
                extracted_chapter: extracted,
                last_chapter: item.last_chapter_number,
                notified: did_notify,
            });
        }
        state
            .subscriptions
            .set_blocked_urls(&state.client, &dev.device_id, dev_blocked)
            .await;
    }

    Ok(Json(CronCheckResponse {
        checked,
        notified,
        details,
    }))
}
