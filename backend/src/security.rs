use std::collections::HashMap;
use std::net::IpAddr;
use std::sync::Mutex;
use std::time::{Duration, Instant};
use url::Url;

/// Maximum allowed size for a single proxied manga page (15 MB) to protect
/// mobile memory/battery against oversized or malicious payloads.
pub const MAX_IMAGE_BYTES: u64 = 15 * 1024 * 1024;

/// Strictly allow raster image MIME types only (blocks HTML, JS, and SVG).
pub fn is_allowed_image_mime(content_type: &str) -> bool {
    let mime = content_type
        .split(';')
        .next()
        .unwrap_or("")
        .trim()
        .to_ascii_lowercase();

    matches!(
        mime.as_str(),
        "image/jpeg" | "image/jpg" | "image/png" | "image/webp" | "image/gif" | "image/avif"
    )
}

/// Verify actual file magic bytes so a hacked server cannot disguise HTML/JS
/// behind a fake `Content-Type: image/png` header.
pub fn has_valid_image_magic_bytes(bytes: &[u8]) -> bool {
    if bytes.len() < 12 {
        return false;
    }
    // JPEG: FF D8 FF
    if bytes.starts_with(&[0xFF, 0xD8, 0xFF]) {
        return true;
    }
    // PNG: 89 50 4E 47 0D 0A 1A 0A
    if bytes.starts_with(&[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) {
        return true;
    }
    // GIF: GIF87a or GIF89a
    if bytes.starts_with(b"GIF87a") || bytes.starts_with(b"GIF89a") {
        return true;
    }
    // WebP: RIFF....WEBP
    if bytes.starts_with(b"RIFF") && &bytes[8..12] == b"WEBP" {
        return true;
    }
    // AVIF / HEIF: ....ftypavif or ....ftypavis
    if &bytes[4..8] == b"ftyp" && (&bytes[8..12] == b"avif" || &bytes[8..12] == b"avis") {
        return true;
    }
    false
}

/// Validate an external URL and block SSRF attempts (localhost / private IPs).
pub fn validate_external_url(raw: &str) -> Result<Url, String> {
    let parsed = Url::parse(raw).map_err(|_| "Invalid URL".to_string())?;
    let scheme = parsed.scheme();
    if scheme != "https" && scheme != "http" {
        return Err("Only http/https URLs are allowed".to_string());
    }

    let host = parsed
        .host_str()
        .ok_or_else(|| "URL has no host".to_string())?
        .to_ascii_lowercase();

    if host == "localhost" || host.ends_with(".local") || host.ends_with(".internal") {
        return Err("Blocked local hostname".to_string());
    }

    if let Ok(ip) = host.parse::<IpAddr>() {
        if is_private_ip(ip) {
            return Err("Blocked private/loopback IP address".to_string());
        }
    }

    Ok(parsed)
}

fn is_private_ip(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v4) => {
            v4.is_loopback()
                || v4.is_private()
                || v4.is_link_local()
                || v4.is_unspecified()
                || v4.is_broadcast()
        }
        IpAddr::V6(v6) => v6.is_loopback() || v6.is_unspecified(),
    }
}

#[derive(Default)]
struct BreakerState {
    failures: u32,
    tripped_until: Option<Instant>,
    last_reason: Option<String>,
}

/// Per-source circuit breaker to automatically pause a website if it goes down,
/// returns anomalous responses, or blocks requests—protecting mobile battery and UX.
pub struct CircuitBreaker {
    threshold: u32,
    cooldown: Duration,
    states: Mutex<HashMap<String, BreakerState>>,
}

impl CircuitBreaker {
    pub fn new(threshold: u32, cooldown: Duration) -> Self {
        Self {
            threshold,
            cooldown,
            states: Mutex::new(HashMap::new()),
        }
    }

    /// Returns `Some(reason)` if the source is currently paused.
    pub fn is_tripped(&self, source_id: &str) -> Option<String> {
        let mut map = self.states.lock().unwrap();
        let entry = map.get_mut(source_id)?;
        if let Some(until) = entry.tripped_until {
            if Instant::now() < until {
                return Some(
                    entry
                        .last_reason
                        .clone()
                        .unwrap_or_else(|| "Source temporarily paused due to anomalies".to_string()),
                );
            }
            // Cooldown expired: reset for half-open retry
            entry.tripped_until = None;
            entry.failures = 0;
        }
        None
    }

    pub fn record_success(&self, source_id: &str) {
        let mut map = self.states.lock().unwrap();
        if let Some(entry) = map.get_mut(source_id) {
            entry.failures = 0;
            entry.tripped_until = None;
            entry.last_reason = None;
        }
    }

    pub fn record_failure(&self, source_id: &str, reason: &str) {
        let mut map = self.states.lock().unwrap();
        let entry = map.entry(source_id.to_string()).or_default();
        entry.failures += 1;
        entry.last_reason = Some(reason.to_string());
        if entry.failures >= self.threshold {
            entry.tripped_until = Some(Instant::now() + self.cooldown);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn blocks_svg_and_html_in_image_proxy() {
        assert!(is_allowed_image_mime("image/jpeg"));
        assert!(is_allowed_image_mime("image/webp; charset=utf-8"));
        assert!(!is_allowed_image_mime("image/svg+xml"));
        assert!(!is_allowed_image_mime("text/html"));
        assert!(!is_allowed_image_mime("application/javascript"));
    }

    #[test]
    fn blocks_ssrf_urls() {
        assert!(validate_external_url("http://127.0.0.1:8080/secret").is_err());
        assert!(validate_external_url("http://192.168.1.1/admin").is_err());
        assert!(validate_external_url("http://localhost:3001").is_err());
        assert!(validate_external_url("file:///etc/passwd").is_err());
        assert!(validate_external_url("https://uploads.mangadex.org/covers/a.jpg").is_ok());
    }

    #[test]
    fn trips_circuit_breaker_after_threshold() {
        let cb = CircuitBreaker::new(2, Duration::from_secs(60));
        assert!(cb.is_tripped("komiku").is_none());
        cb.record_failure("komiku", "HTTP 503");
        assert!(cb.is_tripped("komiku").is_none());
        cb.record_failure("komiku", "HTTP 503");
        assert!(cb.is_tripped("komiku").is_some());
        cb.record_success("komiku");
        assert!(cb.is_tripped("komiku").is_none());
    }

    #[test]
    fn rejects_fake_png_with_script_payload() {
        assert!(!has_valid_image_magic_bytes(b"<script>alert(1)</script>"));
        assert!(!has_valid_image_magic_bytes(b"<!DOCTYPE html><html></html>"));
        assert!(has_valid_image_magic_bytes(&[
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D
        ]));
        assert!(has_valid_image_magic_bytes(&[
            0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01
        ]));
    }
}
