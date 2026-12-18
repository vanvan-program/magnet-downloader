<div align="center">

[简体中文](README.md) | [繁體中文](README.zh-TW.md) | English

<img src="assets/icon/app_icon.png" alt="YukiDL" width="88" height="88" />

# YukiDL

**Lightweight, focused Windows + Android magnet & torrent downloader**

Download magnet links and `.torrent` files directly and quietly to your local storage.

[![Latest Release](https://img.shields.io/github/v/release/vanvan-program/magnet-downloader?style=flat-square&color=2f6fed)](https://github.com/vanvan-program/magnet-downloader/releases/latest)
[![CI](https://img.shields.io/github/actions/workflow/status/vanvan-program/magnet-downloader/ci.yml?branch=main&style=flat-square&label=CI)](https://github.com/vanvan-program/magnet-downloader/actions/workflows/ci.yml)
[![Platform](https://img.shields.io/badge/platform-Windows%20%7C%20Android-4c8bf5?style=flat-square)](#download--install)
[![Stack](https://img.shields.io/badge/stack-Go%20%2B%20Flutter-00ADD8?style=flat-square)](#architecture)

[Highlights](#highlights) · [Download & Install](#download--install) · [Tips & Networking](#tips--networking) · [Architecture](#architecture) · [Local Development](#local-development) · [Changelog](CHANGELOG.md)

</div>

---

## Why YukiDL

- **No ads, no bundles, no built-in search**: A clean P2P downloader focused strictly on magnet/torrent parsing, selective file picking, and reliable downloads.
- **Stop on completion by default**: Automatically stops and releases connections once finished so it doesn't silently consume upload bandwidth; optional seeding by ratio or duration is available in settings.
- **No `.part` clutter, instant resume**: Writes directly to target files while persisting piece-completion state in SQLite, avoiding full re-hashing of large tasks after restarts.
- **Visible download folders**: Defaults to `%USERPROFILE%\Downloads\YukiDL` on Windows and public `Download/YukiDL` on Android so files are immediately visible in system file managers.
- **Adaptive master-detail UI**: One codebase covering desktop 3-column layouts and mobile portrait ergonomics, with instant-apply settings.

---

## Highlights

### 1. Frictionless Task Adding

- **Always-visible Omni-bar**: Supports BT v1 (`urn:btih:`) hex/Base32 hashes plus `dn`, `tr`, `ws`, and `x.pe` parameters; validates and previews resource name & tracker count as you type.
- **Non-intrusive clipboard detection**: Shows a lightweight corner prompt when returning with a magnet link (avoiding modal interruptions and repeated Android 12+ clipboard toasts); Android also supports the system share sheet.
- **Direct `.torrent` disk reading**: Parses `.torrent` files straight from disk (avoiding Base64 bloat and Android Binder limits); Windows supports double-clicking `.torrent` files.

### 2. Responsive Master-Detail UI & Live Monitoring

- **Desktop & mobile layouts**: 3-column desktop view (sidebar + compact task list + detail inspector), drawer on medium screens, and streamlined mobile bar + full-screen details.
- **60-second speed sparklines & ETA**: Live speed graphs in both the top summary and task detail views, alongside real-time speed and ETA per task.
- **Filter, sort & batch actions**: Filter by status (All / Downloading / Selecting Files / Paused / Completed / Error), search by keyword, sort by 5 criteria, and Pause All / Resume All.

### 3. Directory-Tree File Selection & Post-Completion Append

- **Tri-state directory tree**: Collapsible folder tree with checked / indeterminate / unchecked states.
- **Type filters & quick presets**: Filter by type (Video / Subtitles / Images / Audio / Archives / Docs), search within files, and use presets (Select All / None / Invert / Video + Subtitles / Skip <20 MB). Completed files lock automatically to prevent accidental deselection.
- **Append files after completion**: Pick and download additional files from the same torrent even after a task completes, without recreating the task.

### 4. Parse Diagnostics & Network Resilience

- **Step-by-step metadata progress**: Displays `DHT → Trackers → Metadata → Select Files` stages and elapsed wait time; failed parses support in-place retry and one-click magnet copy.
- **P2P health card**: 4-bar sidebar indicator highlighting restricted connectivity with troubleshooting hints.
- **Android foreground service**: Keeps active downloads alive with a live notification showing active count and total download/upload speeds.

### 5. Instant-Apply Settings

- **简体中文 / English** and **System / Light / Dark** themes apply immediately with no Save button required.
- Custom download path, download/upload speed caps, 3 seeding policies (Stop / Ratio / Duration), **HTTP / SOCKS5 proxy**, **metadata timeout (15–600 s)**, DHT, UPnP, and custom tracker lists.

---

## Download & Install

Grab the installer for your platform from [Releases](https://github.com/vanvan-program/magnet-downloader/releases/latest):

| Platform | Requirement | Package Filename | Default Save Path |
| :--- | :--- | :--- | :--- |
| **Windows** | Windows 10 / 11 (64-bit) | `YukiDL-Windows-Setup-v<version>-x64.exe` | `%USERPROFILE%\Downloads\YukiDL` |
| **Android** | Android 7.0+ (`arm64-v8a`) | `YukiDL-Android-v<version>-arm64-v8a.apk` | `Internal Storage/Download/YukiDL` |

- **Windows**: Run the setup installer to register `magnet:` links and `.torrent` file associations automatically.
- **Android**: Allow "Install unknown apps" before installing. Granting "All files access" on first launch saves to public `Download/YukiDL`; otherwise YukiDL falls back to app-private storage.

> Every release includes `SHA256SUMS.txt` and `latest.json` for integrity verification.

---

## Tips & Networking

### Desktop Shortcuts

| Shortcut | Action |
| :---: | :--- |
| `Enter` | Add the magnet link in the top Omni-bar |
| `Esc` | Close the right-hand task detail panel |
| `Space` | Pause or resume the selected task |
| `Delete` | Remove the selected task (with confirmation) |

### Speed & Network Notes

- **Speed depends on peer/seeder availability and network conditions** (unlimited by default). "Low peers" or "Restricted" P2P indicators usually point to sparse seeders or a P2P-restricted network.
- **Restricted networks**: Try using a VPN or configuring a local HTTP / SOCKS5 proxy under `Settings → Network` (restart required), or switch from cellular to Wi-Fi on mobile.
- **Protocol**: Supports BitTorrent v1 (`urn:btih:`) magnet links; BT v2 (`btmh`) is not yet supported.
- **Android folder opening**: Relies on the system file manager's directory URI support; on restrictive ROMs, YukiDL displays the path for one-tap copying.

---

## Architecture

YukiDL uses a **shared Go core + Flutter cross-platform UI** for consistent behavior across Windows and Android:

```mermaid
flowchart LR
    UI["Flutter UI (app/)<br/>Windows 3-column · Android mobile"]
    WIN["Windows Bridge<br/>Worker Isolate + dart:ffi"]
    AND["Android Bridge<br/>Kotlin MethodChannel + CoreService"]
    CORE["Go Core (core/)<br/>Task Manager · Engine (anacrolix/torrent)"]
    DB["Pure-Go SQLite (modernc.org/sqlite)<br/>Tasks · File Lists · Piece State"]

    UI --> WIN --> CORE
    UI --> AND --> CORE
    CORE --> DB
```

| Directory | Description |
| :--- | :--- |
| `core/` | Shared Go torrent engine, magnet/torrent parser, task state machine, SQLite persistence, and Windows DLL / Android gomobile bindings |
| `app/` | Flutter app (responsive UI, directory tree, live sparklines, localization, Android native bridge, Windows E2E tests) |
| `build/` | Windows Inno Setup script (`installer.iss`) and release artifact collection script (`collect_release.sh`) |
| `scripts/` | SemVer sync utility (`bump_version.py` keeping `pubspec.yaml`, `app_info.dart`, `core/pkg/api/api.go`, and `CHANGELOG.md` in sync) |

---

## Local Development

### Prerequisites

- **Go** `1.27+` (MinGW-w64 / `CGO_ENABLED=1` required to build the Windows DLL)
- **Flutter** `3.50+` (Dart SDK `3.14+`)
- **Android builds** (optional): JDK 21, Android NDK 28, `gomobile` / `gobind`

### Commands

```bash
# 1. Run Go static checks and unit tests (with race detector & loopback download tests)
cd core
go vet ./...
go test -race ./... -count=1

# 2. Build Windows core DLL
CGO_ENABLED=1 go build -ldflags "-s -w -extldflags '-static'" \
  -buildmode=c-shared -o ../build/windows/mdcore.dll ./cmd/windows-dll

# 3. Run Flutter analysis, unit tests, and desktop app
cd ../app
flutter pub get
flutter analyze
flutter test
flutter run -d windows
```

---

## Compliance & Responsible Use

**Only download content you have the right to access.**

YukiDL is a general-purpose P2P download client with no built-in search, indexing, or recommendations, and no capability to bypass paywalls, memberships, or access controls.

---

## Versioning & License

- Follows [Semantic Versioning 2.0.0](https://semver.org/). See [CHANGELOG.md](CHANGELOG.md) for release notes.
- Redistribution must comply with the licenses of core third-party dependencies (including `anacrolix/torrent` under MPL-2.0, `modernc.org/sqlite` under BSD-3-Clause, and the Flutter/Dart ecosystem).
