<p align="center">
  <img src="docs/koma-logo.png" alt="Koma Logo" width="110" />
</p>

<h1 align="center">Koma</h1>

A fast, lightweight, **100% standalone Android manga reader** built with **Flutter**, featuring a unified multi-source dashboard, spoken-language filtering, cross-source chapter comparison, and bookmark update notifications.

---

## Download for Android

Scan this QR code with your Android phone to directly download the latest `.apk`:

<p align="center">
  <img src="docs/koma-apk-qr.png" alt="Scan to download Koma Android APK" width="220" />
</p>

- **Direct APK Download:** [Koma.apk](https://github.com/Teddy-Jul/Koma/releases/latest/download/Koma.apk)
- **All Releases:** [github.com/Teddy-Jul/Koma/releases/latest](https://github.com/Teddy-Jul/Koma/releases/latest)

> **Note:** To publish an APK for the QR code, build it with `flutter build apk --release` inside `mobile/` and upload `Koma.apk` to a GitHub Release.

---

## Key Features

- **Unified Main Dashboard:** Combines latest updates and search results from all enabled manga websites in one place—no more opening one extension at a time.
- **Cross-Source Chapter Comparison:** Automatically groups matching titles across sites and surfaces the website with the **most/latest chapters** first (e.g., if *Komiku* has Ch. 50 and *KeiKomik* has Ch. 60, *KeiKomik* is shown first), while letting you switch sources on the detail screen.
- **Language Filtering (`ID` / `EN`):** Filter out sources and chapters in languages you don't speak.
- **Per-Website Browsing & Downloadable Sources:** Browse/search any individual site directly, install presets from the built-in catalog (*MangaDex*, *Komiku*, *Komiku.org*, *KeiKomik*, *Kiryuu*, *WestManga*), or **Add by URL** with automatic layout detection.
- **Bookmarks, History & Update Notifications:** Saved locally in SQLite (`sqflite`) with native Android notifications when bookmarked manga get new chapters.
- **Mobile Reader:** Smooth vertical webtoon scroll mode and horizontal paged mode with tap-to-toggle controls.
- **Security & Crash-Proof Logging:**
  - Never executes remote HTML/JavaScript on your phone (renders decoded raster images and plain text only).
  - SSRF/local-IP URL blocking, MIME allowlist, image magic-byte signature validation, and a per-source **circuit breaker** that pauses failing/anomalous sites for 10 minutes.
  - Global error guards + in-app **Settings → Logs** viewer (`ALL`, `ERROR`, `WARN`, `INFO`) so errors are logged instead of force-closing the app.

---

## Project Structure

```text
Koma/
├── mobile/                 # Standalone Flutter Android app (Dart + SQLite + HTML scraper engine)
│   ├── lib/engine/         # On-device scrapers, comparison, security & circuit breaker
│   ├── lib/screens/        # Dashboard, Detail, Reader, Library, Sources, Settings & Logs
│   └── lib/services/       # SQLite DB, Notifications, Crash-proof Logger
├── backend/                # Optional Rust (Axum) scraper & image proxy server
└── docs/                   # Documentation assets (download QR code)
```

---

## Building from Source

### Android App (`mobile/`)
```powershell
cd mobile
flutter pub get
flutter test
flutter build apk --release
```
The release APK will be generated at `mobile/build/app/outputs/flutter-apk/app-release.apk`.

### Optional Rust Backend (`backend/`)
If you ever want to run a central scraper/proxy server instead of on-device scraping:
```powershell
cd backend
cargo test
cargo run
```
