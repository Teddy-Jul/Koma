<p align="center">
  <img src="docs/koma-logo.png" alt="Koma Logo" width="110" />
</p>

<h1 align="center">Koma</h1>

A fast, lightweight, **100% standalone Android manga reader** built with **Flutter**, featuring a unified multi-source dashboard, language filtering, cross-source chapter comparison, and bookmark update notifications.

---

## Download for Android

Scan this QR code with your Android phone to directly download the latest `.apk`:

<p align="center">
  <img src="docs/koma-apk-qr.png" alt="Scan to download Koma Android APK" width="220" />
</p>

- **Direct APK Download:** [Koma.apk](https://github.com/Teddy-Jul/Koma/releases/latest/download/Koma.apk)
- **All Releases:** [github.com/Teddy-Jul/Koma/releases/latest](https://github.com/Teddy-Jul/Koma/releases/latest)

> **Note:** To publish an APK for the QR code, build it with `flutter build apk --release` inside `mobile/` and upload `Koma.apk` as `Koma.apk` to a GitHub Release.

---

## Key Features

- **Unified Main Dashboard:** Combines latest updates and search results from all enabled manga websites in one place with infinite scroll pagination and an Apply-button filter sheet (websites, genres, chapter range, type, and sort).
- **Cross-Source Chapter Comparison:** Automatically groups matching titles across sites and surfaces the website with the **most/latest chapters** first, while letting you switch alternative sources on the detail screen.
- **Universal "Add by URL" Engine:** Add any manga website by URL with automatic layout detection (`restApi`, `htmxArchive`, `mangaStream`, `madara`, `inertia`, `generic`), single-manga chapter-link site support, and an automatic WebView fallback + manual WebView session screen for JS-rendered or protected sites.
- **Language Filtering (`ID` / `EN`):** Configure your spoken languages in **Settings -> Language** to filter Dashboard feeds, detail chapters, and update checks.
- **Per-Website Browsing & Incognito Mode:** Browse or search any individual website directly, and toggle per-source **Incognito Mode** to skip saving history, bookmarks, or read state.
- **Mobile Reader & Chapter Management:** Vertical webtoon scroll mode and horizontal paged mode (default configurable in Settings), pinch-to-zoom, 75% next-chapter preloading, seamless scroll-to-next chapter, per-panel retry, newest/oldest chapter sort, and long-press read/unread actions.
- **Bookmarks, History & Folder Backup:** Saved locally in SQLite (`sqflite`) with Android bookmark update notifications, multi-select batch removal, and scheduled/manual folder backup & restore via Android Storage Access Framework (no broad storage permission required).
- **Security & Crash-Proof Logging:**
  - Never executes remote HTML/JavaScript/SVG in the reader (renders decoded raster images and plain text only).
  - SSRF/local/IPv6 URL blocking across HTTP and WebView navigation, MIME allowlist, image magic-byte validation, validated backup JSON imports, redacted logs, and a per-source **circuit breaker** that pauses failing sites for 10 minutes.
  - Global error guards, **Settings -> Privacy & Cookies** (clear WebView and source cookies), and **Settings -> App Logs** (`ALL`, `ERROR`, `WARN`, `INFO`).

---

## Project Structure

```text
Koma/
├── mobile/                 # Standalone Flutter Android app (Dart + SQLite + unified scraper engine)
│   ├── lib/engine/         # CustomSiteSource, comparison, WebView fallback, security & circuit breaker
│   ├── lib/screens/        # Dashboard, Detail, Reader, Library, Sources, WebView, Settings & Logs
│   ├── lib/services/       # SQLite DB, SAF BackupService, Notifications, Crash-proof Logger
│   └── lib/widgets/        # Shared filter sheet
├── backend/                # Optional Rust (Axum) scraper & image proxy server
└── docs/                   # Documentation assets (logo and download QR code)
```
