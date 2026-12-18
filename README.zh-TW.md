<div align="center">

[简体中文](README.md) | 繁體中文 | [English](README.en.md)

<img src="assets/icon/app_icon.png" alt="YukiDL" width="88" height="88" />

# YukiDL

**輕量、專注的 Windows + Android 雙端磁力下載器**

把磁力連結與 `.torrent` 種子裡的內容，直接、安靜地下載到本機。

[![Latest Release](https://img.shields.io/github/v/release/vanvan-program/magnet-downloader?style=flat-square&color=2f6fed)](https://github.com/vanvan-program/magnet-downloader/releases/latest)
[![CI](https://img.shields.io/github/actions/workflow/status/vanvan-program/magnet-downloader/ci.yml?branch=main&style=flat-square&label=CI)](https://github.com/vanvan-program/magnet-downloader/actions/workflows/ci.yml)
[![Platform](https://img.shields.io/badge/platform-Windows%20%7C%20Android-4c8bf5?style=flat-square)](#下載與安裝)
[![Stack](https://img.shields.io/badge/stack-Go%20%2B%20Flutter-00ADD8?style=flat-square)](#架構設計)

[功能亮點](#功能亮點) · [下載與安裝](#下載與安裝) · [使用技巧與網路說明](#使用技巧與網路說明) · [架構設計](#架構設計) · [本機開發](#本機開發) · [更新日誌](CHANGELOG.md)

</div>

---

## 為什麼選擇 YukiDL

- **無廣告、無綑綁、不內建資源搜尋**：純粹的 P2P 下載工具，專注把磁力與種子解析、選檔、下載做好。
- **預設下完即停**：下載完成即自動停止並釋放連線，不預設背景做種佔用頻寬；需要時可在設定中依分享率或時長開啟。
- **無 `.part` 殘留，重啟秒續傳**：直接寫入目標檔案，借助 SQLite 持久化分片完成狀態，大體積任務重啟無需全量重新校驗。
- **儲存位置直接可見**：Windows 預設儲存在 `下載\YukiDL`，Android 預設儲存在公共 `Download/YukiDL`，系統檔案管理員直接可見。
- **主從響應式體驗**：一套程式碼涵蓋桌面寬螢幕三欄與手機直式互動，所有設定即時生效。

---

## 功能亮點

### 1. 即貼即下，零打擾新增

- **常駐頂部新增列（Omni-bar）**：支援 BT v1（`urn:btih:`）hex / Base32 雜湊及 `dn`、`tr`、`ws`、`x.pe` 欄位；輸入時即時校驗並預覽資源名稱與 Tracker 數量，按 Enter 即新增。
- **非模態剪貼簿辨識**：複製磁鏈切回應用時，僅在右下角彈出輕量提示卡片，避免打斷目前操作，也不觸發 Android 12+ 反覆隱私彈窗；Android 同時支援系統分享面板直接分享磁鏈。
- **種子檔案直接讀碟**：支援選擇 `.torrent` 種子檔直接讀碟解析（規避大種子 Base64 膨脹與 Android Binder 限制），Windows 支援直接雙擊或啟動參數開啟 `.torrent`。

### 2. 主從響應式介面與即時監控

- **寬螢幕 / 行動端自適應**：寬螢幕為「左側狀態導覽 + 中間緊湊任務列 + 右側詳情面板」三欄版面；中螢幕為右側抽屜；行動端切換為精簡頂列 + 水平分類篩選 + 全螢幕詳情頁。
- **60 秒即時速度曲線與 ETA**：頂部概覽與任務詳情皆內建 60 秒即時速度折線圖（Sparkline），任務列清晰顯示即時速度與預估剩餘時間（ETA）。
- **檢索、排序與批次操作**：支援依狀態分類（全部 / 下載中 / 待選擇檔案 / 已暫停 / 已完成 / 出錯）、關鍵字搜尋、5 種排序方式（最近新增 / 名稱 / 進度 / 速度 / 大小）以及「全部暫停 / 全部開始」。

### 3. 目錄樹選檔與完成後追加

- **目錄樹三態勾選**：依種子目錄結構顯示檔案，支援資料夾摺疊與三態勾選（全選 / 部分選 / 未選）。
- **類型篩選與快捷勾選**：支援依類型篩選（影片 / 字幕 / 圖片 / 音訊 / 壓縮檔 / 文件）、檔內搜尋，以及「全選 / 全不選 / 反選 / 僅影片+字幕 / 略過 <20MB」快捷選擇；已下完的檔案自動鎖定防誤取消。
- **下載完成後繼續追加**：任務結束後仍可在詳情面板的「檔案」頁繼續勾選並下載同資源的其他檔案，無需移除重建任務。

### 4. 解析視覺化與網路健壯性

- **解析分步進度**：取得磁鏈中繼資料時即時顯示 `連線 DHT → 請求 Tracker → 下載中繼資料 → 選擇檔案` 四步狀態與已等待時長；失敗時支援原地重試（保留原儲存路徑與順序）並一鍵複製磁鏈。
- **P2P 連線狀態卡**：側欄以 4 格訊號條即時反映目前節點健康度，僅在連線受限時高亮提醒，並在詳情頁提供針對性排查建議。
- **Android 背景保活與動態通知**：活躍下載期間自動執行前景服務，通知列即時同步活躍任務數與總下載 / 上傳速度。

### 5. 即時生效設定

- 支援 **简体中文 / English** 與 **跟隨系統 / 淺色 / 深色** 主題，修改即時生效，無需額外點擊「儲存」。
- 支援自訂下載目錄（桌面端可一鍵瀏覽資料夾）、開關式下載/上傳限速、三段式做種策略（下完即停 / 依分享率 / 依時長）、**HTTP / SOCKS5 代理**、**中繼資料解析逾時（15–600 秒）**、DHT、UPnP 與自訂 Tracker 清單。

---

## 下載與安裝

前往 [Releases](https://github.com/vanvan-program/magnet-downloader/releases/latest) 頁面下載對應平台的安裝包：

| 平台 | 系統需求 | 安裝包檔名 | 預設儲存目錄 |
| :--- | :--- | :--- | :--- |
| **Windows** | Windows 10 / 11（64 位元） | `YukiDL-Windows-Setup-v<版本號>-x64.exe` | `%USERPROFILE%\Downloads\YukiDL` |
| **Android** | Android 7.0+（arm64-v8a） | `YukiDL-Android-v<版本號>-arm64-v8a.apk` | `內部儲存空間/Download/YukiDL` |

- **Windows**：執行安裝程式即可完成安裝，自動註冊 `magnet:` 協定與 `.torrent` 檔案關聯。
- **Android**：安裝前需在系統設定允許「安裝未知來源應用程式」。首次啟動會引導授予「所有檔案存取權限」，授權後下載檔案將儲存在公共 `Download/YukiDL` 目錄；若暫不授權，會自動回退至應用專屬目錄。

> 發布頁同時提供 `SHA256SUMS.txt` 與 `latest.json` 用於校驗安裝包完整性。

---

## 使用技巧與網路說明

### 桌面端快速鍵

| 快速鍵 | 作用 |
| :---: | :--- |
| `Enter` | 在頂部輸入列直接新增磁力連結 |
| `Esc` | 關閉右側任務詳情面板 |
| `Space` | 暫停或繼續目前選中的任務 |
| `Delete` | 移除目前選中的任務（彈出一次確認） |

### 關於下載速度與網路環境

- **下載速度取決於資源做種數與網路環境**（用戶端預設不限速）。當任務列出現「節點少」標記或側欄 P2P 連線提示「受限」時，通常代表資源做種者稀少或目前網路限制了 P2P 連線。
- **受限網路建議**：建議開啟加速器 / 代理（VPN）後再下載，或在設定頁「網路」中填入本機 HTTP / SOCKS5 代理位址並重啟應用，也可在行動端嘗試從行動網路切換至 Wi-Fi。
- **協定說明**：核心目前支援 BitTorrent v1（`urn:btih:`）磁力連結，暫不支援 BT v2（`btmh`）。
- **Android 開啟資料夾**：依賴系統檔案管理員對目錄 URI 的支援，部分客製 ROM 可能限制第三方跳轉，此時應用會彈出儲存路徑供一鍵複製前往。

---

## 架構設計

YukiDL 採用 **Go 共用核心 + Flutter 雙端介面** 架構，確保 Windows 與 Android 行為一致且核心邏輯可獨立測試：

```mermaid
flowchart LR
    UI["Flutter UI (app/)<br/>Windows 寬螢幕三欄 · Android 行動端"]
    WIN["Windows 橋接<br/>背景 Worker Isolate + dart:ffi"]
    AND["Android 橋接<br/>Kotlin MethodChannel + CoreService"]
    CORE["Go 核心 (core/)<br/>Task Manager · Engine (anacrolix/torrent)"]
    DB["純 Go SQLite (modernc.org/sqlite)<br/>任務紀錄 · 檔案清單 · 分片完成持久化"]

    UI --> WIN --> CORE
    UI --> AND --> CORE
    CORE --> DB
```

| 目錄 | 說明 |
| :--- | :--- |
| `core/` | Go 共用下載引擎、磁鏈/種子解析、任務狀態機、SQLite 持久化及 Windows DLL / Android gomobile 匯出層 |
| `app/` | Flutter 雙端應用（響應式主從介面、目錄樹、即時曲線、雙語字典、Android 原生橋接與 Windows E2E 測試） |
| `build/` | Windows Inno Setup 安裝腳本（`installer.iss`）與發布產物歸集校驗腳本（`collect_release.sh`） |
| `scripts/` | 語意化版本號同步工具（`bump_version.py`，同步維護 `pubspec.yaml`、`app_info.dart`、`core/pkg/api/api.go` 與 `CHANGELOG.md`） |

---

## 本機開發

### 前置需求

- **Go** `1.27+`（Windows 編譯 DLL 需 MinGW-w64 / `CGO_ENABLED=1`）
- **Flutter** `3.50+`（Dart SDK `3.14+`）
- **Android 打包**（可選）：JDK 21、Android NDK 28、`gomobile` / `gobind`

### 常用指令

```bash
# 1. 執行 Go 核心靜態檢查與單元測試（含競態檢測與本機迴圈下載測試）
cd core
go vet ./...
go test -race ./... -count=1

# 2. 編譯 Windows 核心 DLL
CGO_ENABLED=1 go build -ldflags "-s -w -extldflags '-static'" \
  -buildmode=c-shared -o ../build/windows/mdcore.dll ./cmd/windows-dll

# 3. 執行 Flutter 靜態分析、單元測試與桌面端執行
cd ../app
flutter pub get
flutter analyze
flutter test
flutter run -d windows
```

---

## 合規與使用須知

**請僅下載你有權取得的內容。**

YukiDL 是通用的 P2P 下載工具，不內建任何資源搜尋、索引或內容推薦，也不提供繞過付費牆、會員專享或任何存取控制的能力。

---

## 版本與授權

- 本專案遵循 [語意化版本 2.0.0](https://semver.org/lang/zh-TW/)，詳細變更紀錄見 [CHANGELOG.md](CHANGELOG.md)。
- 對外分發時請一併遵守核心第三方相依套件的開源授權（包括但不限於 `anacrolix/torrent` 的 MPL-2.0、`modernc.org/sqlite` 的 BSD-3-Clause 及 Flutter/Dart 生態相關授權）。
