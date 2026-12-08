use axum::{
    body::Body,
    extract::{Query, State},
    http::{header, StatusCode},
    response::Response,
};
use serde::Deserialize;

use crate::security::{
    has_valid_image_magic_bytes, is_allowed_image_mime, validate_external_url, MAX_IMAGE_BYTES,
};
use crate::AppState;

#[derive(Deserialize)]
pub struct ProxyQuery {
    pub url: String,
    pub source: Option<String>,
}

pub async fn proxy_image(
    State(state): State<AppState>,
    Query(params): Query<ProxyQuery>,
) -> Result<Response, (StatusCode, String)> {
    let parsed = validate_external_url(&params.url)
        .map_err(|msg| (StatusCode::BAD_REQUEST, msg))?;

    let mut req = state.client.get(parsed.as_str()).header(
        header::ACCEPT,
        "image/avif,image/webp,image/apng,image/*,*/*;q=0.8",
    );

    if let Some(src_id) = params.source.as_deref() {
        if let Some(source) = state.registry.get(src_id) {
            for (k, v) in source.image_headers() {
                req = req.header(k, v);
            }
        }
    }

    let upstream = req
        .send()
        .await
        .map_err(|e| (StatusCode::BAD_GATEWAY, format!("Proxy error: {e}")))?;

    if !upstream.status().is_success() {
        return Err((
            StatusCode::from_u16(upstream.status().as_u16()).unwrap_or(StatusCode::BAD_GATEWAY),
            format!("Upstream returned {}", upstream.status()),
        ));
    }

    if let Some(len) = upstream.content_length() {
        if len > MAX_IMAGE_BYTES {
            return Err((
                StatusCode::PAYLOAD_TOO_LARGE,
                "Image exceeds 15MB safety limit".to_string(),
            ));
        }
    }

    let content_type = upstream
        .headers()
        .get(header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .unwrap_or("")
        .to_string();

    if !is_allowed_image_mime(&content_type) {
        return Err((
            StatusCode::BAD_GATEWAY,
            format!("Blocked non-image content-type: {content_type}"),
        ));
    }

    let bytes = upstream
        .bytes()
        .await
        .map_err(|e| (StatusCode::BAD_GATEWAY, format!("Failed to read image: {e}")))?;

    if bytes.len() as u64 > MAX_IMAGE_BYTES {
        return Err((
            StatusCode::PAYLOAD_TOO_LARGE,
            "Image exceeds 15MB safety limit".to_string(),
        ));
    }

    if !has_valid_image_magic_bytes(&bytes) {
        return Err((
            StatusCode::BAD_GATEWAY,
            "Blocked suspicious payload: file signature does not match a valid image".to_string(),
        ));
    }

    Response::builder()
        .status(StatusCode::OK)
        .header(header::CONTENT_TYPE, content_type)
        .header("X-Content-Type-Options", "nosniff")
        .header(
            header::CACHE_CONTROL,
            "public, max-age=86400, stale-while-revalidate=604800",
        )
        .body(Body::from(bytes))
        .map_err(|e| (StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))
}
