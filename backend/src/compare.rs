use std::collections::HashMap;
use crate::models::{MangaSummary, SourceMatch};

/// Normalize a manga title for cross-source matching.
/// Strips bracketed tags like `(Official)` or `[ID]`, punctuation, and extra spaces.
pub fn normalize_title(title: &str) -> String {
    let mut out = String::with_capacity(title.len());
    let mut paren_depth = 0usize;
    let mut bracket_depth = 0usize;

    for ch in title.chars() {
        match ch {
            '(' => paren_depth += 1,
            ')' => paren_depth = paren_depth.saturating_sub(1),
            '[' => bracket_depth += 1,
            ']' => bracket_depth = bracket_depth.saturating_sub(1),
            _ if paren_depth == 0 && bracket_depth == 0 => {
                if ch.is_alphanumeric() {
                    for lower in ch.to_lowercase() {
                        out.push(lower);
                    }
                } else {
                    out.push(' ');
                }
            }
            _ => {}
        }
    }

    out.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// Extract numeric chapter value from strings like "Ch. 60.5", "Chapter 50", "120".
pub fn parse_chapter_number(raw: Option<&str>) -> f64 {
    let text = match raw {
        Some(t) if !t.trim().is_empty() => t,
        _ => return 0.0,
    };

    let mut num_buf = String::new();
    let mut seen_digit = false;
    let mut seen_dot = false;

    for ch in text.chars() {
        if ch.is_ascii_digit() {
            num_buf.push(ch);
            seen_digit = true;
        } else if ch == '.' && seen_digit && !seen_dot {
            num_buf.push(ch);
            seen_dot = true;
        } else if seen_digit {
            break;
        }
    }

    num_buf.parse::<f64>().unwrap_or(0.0)
}

/// Merge manga results from multiple websites.
/// When duplicate titles appear across sources, the source with the highest
/// chapter number wins as the primary result, while other sources are attached
/// to `alternatives` so the user can still switch sources on the detail screen.
pub fn merge_and_compare(items: Vec<MangaSummary>) -> Vec<MangaSummary> {
    let mut groups: HashMap<String, Vec<MangaSummary>> = HashMap::new();
    let mut order: Vec<String> = Vec::new();

    for item in items {
        let key = normalize_title(&item.title);
        let group_key = if key.is_empty() {
            format!("{}:{}", item.source_id, item.id)
        } else {
            key
        };

        if !groups.contains_key(&group_key) {
            order.push(group_key.clone());
        }
        groups.entry(group_key).or_default().push(item);
    }

    let mut merged = Vec::with_capacity(order.len());
    for key in order {
        let mut group = match groups.remove(&key) {
            Some(g) if !g.is_empty() => g,
            _ => continue,
        };

        // Sort descending by chapter_number so the site with the most/latest chapters is first
        group.sort_by(|a, b| {
            b.chapter_number
                .partial_cmp(&a.chapter_number)
                .unwrap_or(std::cmp::Ordering::Equal)
        });

        let mut winner = group.remove(0);
        let mut alternatives: Vec<SourceMatch> = Vec::new();

        // Include winner in alternatives if there are other sources so detail view can show all
        if !group.is_empty() {
            alternatives.push(SourceMatch {
                source_id: winner.source_id.clone(),
                source_name: winner.source_name.clone(),
                manga_id: winner.id.clone(),
                latest_chapter: winner.latest_chapter.clone(),
                chapter_number: winner.chapter_number,
            });
            for other in group {
                // Avoid duplicate entries from the exact same source
                if alternatives
                    .iter()
                    .any(|m| m.source_id == other.source_id && m.manga_id == other.id)
                {
                    continue;
                }
                alternatives.push(SourceMatch {
                    source_id: other.source_id,
                    source_name: other.source_name,
                    manga_id: other.id,
                    latest_chapter: other.latest_chapter,
                    chapter_number: other.chapter_number,
                });
            }
        }

        winner.alternatives = alternatives;
        merged.push(winner);
    }

    merged
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::models::MangaType;

    fn make_item(source_id: &str, title: &str, ch: &str, num: f64) -> MangaSummary {
        MangaSummary {
            id: format!("{source_id}-id"),
            source_id: source_id.to_string(),
            source_name: source_id.to_string(),
            title: title.to_string(),
            cover_url: String::new(),
            latest_chapter: Some(ch.to_string()),
            chapter_number: num,
            manga_type: MangaType::Manhwa,
            status: None,
            langs: vec!["id".to_string()],
            alternatives: vec![],
        }
    }

    #[test]
    fn picks_source_with_more_chapters() {
        let komiku = make_item("komiku", "Solo Leveling", "Ch. 50", 50.0);
        let keikomik = make_item("keikomik", "Solo Leveling (Official)", "Ch. 60", 60.0);

        let result = merge_and_compare(vec![komiku, keikomik]);
        assert_eq!(result.len(), 1);
        assert_eq!(result[0].source_id, "keikomik");
        assert_eq!(result[0].chapter_number, 60.0);
        assert_eq!(result[0].alternatives.len(), 2);
    }

    #[test]
    fn parses_chapter_numbers() {
        assert_eq!(parse_chapter_number(Some("Chapter 125.5")), 125.5);
        assert_eq!(parse_chapter_number(Some("Ch. 50")), 50.0);
        assert_eq!(parse_chapter_number(None), 0.0);
    }
}
