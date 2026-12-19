# Reza Cloudflare Update Source (`https://reza.vki.im`)

Cloudflare Worker serving both **Reza for iOS** (AltStore / SideStore source & auto-update mirror) and **Reza for macOS** (auto-update metadata fallback, Sparkle appcast, and streaming DMG/ZIP proxy).

## Endpoints

| Path | Purpose |
| --- | --- |
| `GET /` | Dual-platform landing page (macOS arm64/x86_64 DMG downloads + iOS AltStore/SideStore one-click add) |
| `GET /macos/update/latest.json` | Reza macOS GitHub-compatible release metadata fallback (includes `fallback_download_url`) |
| `GET /macos/download/:tag/:filename` | Streaming proxy for official `RegramDev/Regram-macos` `.dmg`/`.zip` packages (`HEAD` / `Range`) |
| `GET /macos/download/latest?arch=arm64\|x86_64` | 302 redirect to the latest macOS DMG for the requested architecture |
| `GET /macos/appcast.xml?arch=arm64\|x86_64` | Sparkle-compatible XML appcast feed |
| `GET /macos/health` | macOS sync status check |
| `GET /source.json` | iOS AltStore / SideStore v2 source manifest (alias `/altstore.json`) |
| `GET /update/latest.json` | iOS auto-update metadata fallback |
| `GET /download/:tag/:filename` | Streaming proxy for official `RegramDev/Regram-ios` `.ipa` packages |
| `GET /download/latest` | 302 redirect to latest iOS IPA |
| `GET /assets/icon.png` | Cached Reza app icon |
| `GET /health` | Combined iOS + macOS sync health status |

## Bindings & Schedule

- **KV Namespace**: `REZA_SOURCE_KV` (`releases_snapshot_v1` for iOS, `macos_releases_snapshot_v1` for macOS)
- **Cron Trigger**: `*/15 * * * *` (syncs both repositories with ETag caching and Atom + `SHA256SUMS.txt`/`.sha256` fallback)
- **Optional Secret**: `GITHUB_TOKEN`

## Offline Tests

```sh
node --test cloudflare/reza-source/worker.test.mjs
```
