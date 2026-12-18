<div align="center">

简体中文 | [繁體中文](README.zh-TW.md) | [English](README.en.md)

<img src="assets/icon/app_icon.png" alt="YukiDL" width="88" height="88" />

# YukiDL

**轻量、专注的 Windows + Android 双端磁力下载器**

把磁力链接和 `.torrent` 种子里的内容，直接、安静地下载到本地。

[![Latest Release](https://img.shields.io/github/v/release/vanvan-program/magnet-downloader?style=flat-square&color=2f6fed)](https://github.com/vanvan-program/magnet-downloader/releases/latest)
[![CI](https://img.shields.io/github/actions/workflow/status/vanvan-program/magnet-downloader/ci.yml?branch=main&style=flat-square&label=CI)](https://github.com/vanvan-program/magnet-downloader/actions/workflows/ci.yml)
[![Platform](https://img.shields.io/badge/platform-Windows%20%7C%20Android-4c8bf5?style=flat-square)](#下载与安装)
[![Stack](https://img.shields.io/badge/stack-Go%20%2B%20Flutter-00ADD8?style=flat-square)](#架构设计)

[功能亮点](#功能亮点) · [下载与安装](#下载与安装) · [使用技巧与网络说明](#使用技巧与网络说明) · [架构设计](#架构设计) · [本地开发](#本地开发) · [更新日志](CHANGELOG.md)

</div>

---

## 为什么选择 YukiDL

- **无广告、无捆绑、不内置资源搜索**：纯粹的 P2P 下载工具，专注把磁力与种子解析、选文件、下载做好。
- **默认下完即停**：下载完成即自动停止并释放连接，不默认后台做种占带宽；需要时可在设置中按分享率或时长开启。
- **无 `.part` 残留，重启秒续传**：直接写入目标文件，借助 SQLite 持久化分片完成状态，大体积任务重启无需全量重新校验。
- **保存位置直接可见**：Windows 默认保存在 `下载\YukiDL`，Android 默认保存在公共 `Download/YukiDL`，系统文件管理器直接可见。
- **主从响应式体验**：一套代码覆盖桌面宽屏三栏与手机竖屏交互，所有设置即时生效。

---

## 功能亮点

### 1. 即贴即下，零打扰添加

- **常驻顶部添加栏（Omni-bar）**：支持 BT v1（`urn:btih:`）hex / Base32 哈希及 `dn`、`tr`、`ws`、`x.pe` 字段；输入时实时校验并预览资源名称与 Tracker 数量，回车即添加。
- **非模态剪贴板识别**：复制磁链切回应用时，仅在右下角弹出轻量提示卡片，避免打断当前操作，也不触发 Android 12+ 反复隐私弹窗；Android 同时支持系统分享面板直接分享磁链。
- **种子文件直接读盘**：支持选择 `.torrent` 种子文件直接读盘解析（规避大种子 Base64 膨胀与 Android Binder 限制），Windows 支持直接双击或启动参数打开 `.torrent`。

### 2. 主从响应式界面与实时监控

- **宽屏 / 移动端自适应**：宽屏为「左侧状态导航 + 中间紧凑任务行 + 右侧详情面板」三栏布局；中屏为右侧抽屉；移动端切换为精简顶栏 + 水平分类筛选 + 全屏详情页。
- **60 秒实时速度曲线与 ETA**：顶部概览与任务详情均内置 60 秒实时速度折线图（Sparkline），任务行清晰展示实时速度与预计剩余时间（ETA）。
- **检索、排序与批量操作**：支持按状态分类（全部 / 下载中 / 待选择文件 / 已暂停 / 已完成 / 出错）、关键词搜索、5 种排序方式（最近添加 / 名称 / 进度 / 速度 / 大小）以及「全部暂停 / 全部开始」。

### 3. 目录树文件选择与完成后追加

- **目录树三态勾选**：按种子目录结构展示文件，支持文件夹折叠与三态勾选（全选 / 部分选 / 未选）。
- **类型筛选与快捷勾选**：支持按类型筛选（视频 / 字幕 / 图片 / 音频 / 压缩包 / 文档）、文件内搜索，以及「全选 / 全不选 / 反选 / 仅视频+字幕 / 跳过 <20MB」快捷选择；已下完的文件自动锁定防误取消。
- **下载完成后继续追加**：任务结束后仍可在详情面板的「文件」页继续勾选并下载同资源的其他文件，无需移除重建任务。

### 4. 解析可视化与网络健壮性

- **解析分步进度**：获取磁链元数据时实时展示 `连接 DHT → 请求 Tracker → 下载元数据 → 选择文件` 四步状态与已等待时长；失败时支持原地重试（保留原保存路径与顺序）并一键复制磁链。
- **P2P 连接状态卡**：侧栏以 4 格信号条实时反映当前节点健康度，仅在连接受限时高亮提醒，并在详情页提供针对性排查建议。
- **Android 后台保活与动态通知**：活跃下载期间自动运行前台服务，通知栏实时同步活跃任务数与总下载 / 上传速度。

### 5. 即时生效设置

- 支持 **简体中文 / English** 与 **跟随系统 / 浅色 / 深色** 主题，修改即时生效，无需额外点击「保存」。
- 支持自定义下载目录（桌面端可一键浏览文件夹）、开关式下载/上传限速、三段式做种策略（下完即停 / 按分享率 / 按时长）、**HTTP / SOCKS5 代理**、**元数据解析超时（15–600 秒）**、DHT、UPnP 与自定义 Tracker 列表。

---

## 下载与安装

前往 [Releases](https://github.com/vanvan-program/magnet-downloader/releases/latest) 页面下载对应平台的安装包：

| 平台 | 系统要求 | 安装包文件名 | 默认保存目录 |
| :--- | :--- | :--- | :--- |
| **Windows** | Windows 10 / 11（64 位） | `YukiDL-Windows-Setup-v<版本号>-x64.exe` | `%USERPROFILE%\Downloads\YukiDL` |
| **Android** | Android 7.0+（arm64-v8a） | `YukiDL-Android-v<版本号>-arm64-v8a.apk` | `内部存储/Download/YukiDL` |

- **Windows**：运行安装程序即可完成安装，自动注册 `magnet:` 协议与 `.torrent` 文件关联。
- **Android**：安装前需在系统设置允许「安装未知来源应用」。首次启动会引导授予「所有文件访问权限」，授权后下载文件将保存在公共 `Download/YukiDL` 目录，便于在系统文件管理器中直接查看；若暂不授权，会自动回退至应用专属目录。

> 发布页同时提供 `SHA256SUMS.txt` 与 `latest.json` 用于校验安装包完整性。

---

## 使用技巧与网络说明

### 桌面端快捷键

| 快捷键 | 作用 |
| :---: | :--- |
| `Enter` | 在顶部输入栏直接添加磁力链接 |
| `Esc` | 关闭右侧任务详情面板 |
| `Space` | 暂停或继续当前选中的任务 |
| `Delete` | 移除当前选中的任务（弹出一次确认） |

### 关于下载速度与网络环境

- **下载速度取决于资源做种数与网络环境**（客户端默认不限速）。当任务行出现「节点少」标记或侧栏 P2P 连接提示「受限」时，通常意味着资源做种者稀少或当前网络限制了 P2P 连接。
- **受限网络建议**：建议开启加速器 / 代理（VPN）后再下载，或在设置页「网络」中填入本地 HTTP / SOCKS5 代理地址并重启应用，也可在移动端尝试从蜂窝网络切换至 Wi-Fi。
- **协议说明**：内核当前支持 BitTorrent v1（`urn:btih:`）磁力链接，暂不支持 BT v2（`btmh`）。
- **Android 打开文件夹**：依赖系统文件管理器对目录 URI 的支持，部分定制 ROM 可能限制第三方跳转，此时应用会弹出保存路径供一键复制前往。

---

## 架构设计

YukiDL 采用 **Go 共享内核 + Flutter 双端界面** 架构，保证 Windows 与 Android 行为一致且核心逻辑可独立测试：

```mermaid
flowchart LR
    UI["Flutter UI (app/)<br/>Windows 宽屏三栏 · Android 移动端"]
    WIN["Windows 桥接<br/>后台 Worker Isolate + dart:ffi"]
    AND["Android 桥接<br/>Kotlin MethodChannel + CoreService"]
    CORE["Go 核心 (core/)<br/>Task Manager · Engine (anacrolix/torrent)"]
    DB["纯 Go SQLite (modernc.org/sqlite)<br/>任务记录 · 文件列表 · 分片完成持久化"]

    UI --> WIN --> CORE
    UI --> AND --> CORE
    CORE --> DB
```

| 目录 | 说明 |
| :--- | :--- |
| `core/` | Go 共享下载引擎、磁链/种子解析、任务状态机、SQLite 持久化及 Windows DLL / Android gomobile 导出层 |
| `app/` | Flutter 双端应用（响应式主从界面、目录树、实时曲线、双语字典、Android 原生桥接与 Windows E2E 测试） |
| `build/` | Windows Inno Setup 安装脚本（`installer.iss`）与发布产物归集校验脚本（`collect_release.sh`） |
| `scripts/` | 语义化版本号同步工具（`bump_version.py`，同步维护 `pubspec.yaml`、`app_info.dart`、`core/pkg/api/api.go` 与 `CHANGELOG.md`） |

---

## 本地开发

### 前置要求

- **Go** `1.27+`（Windows 编译 DLL 需 MinGW-w64 / `CGO_ENABLED=1`）
- **Flutter** `3.50+`（Dart SDK `3.14+`）
- **Android 打包**（可选）：JDK 21、Android NDK 28、`gomobile` / `gobind`

### 常用命令

```bash
# 1. 运行 Go 核心静态检查与单元测试（含竞态检测与本地回环下载测试）
cd core
go vet ./...
go test -race ./... -count=1

# 2. 编译 Windows 核心 DLL
CGO_ENABLED=1 go build -ldflags "-s -w -extldflags '-static'" \
  -buildmode=c-shared -o ../build/windows/mdcore.dll ./cmd/windows-dll

# 3. 运行 Flutter 静态分析、单元测试与桌面端运行
cd ../app
flutter pub get
flutter analyze
flutter test
flutter run -d windows
```

---

## 合规与使用须知

**请仅下载你有权获取的内容。**

YukiDL 是通用的 P2P 下载工具，不内置任何资源搜索、索引或内容推荐，也不提供绕过付费墙、会员专享或任何访问控制的能力。

---

## 版本与许可

- 本项目遵循 [语义化版本 2.0.0](https://semver.org/lang/zh-CN/)，详细变更记录见 [CHANGELOG.md](CHANGELOG.md)。
- 对外分发时请一并遵守核心第三方依赖的开源许可（包括但不限于 `anacrolix/torrent` 的 MPL-2.0、`modernc.org/sqlite` 的 BSD-3-Clause 及 Flutter/Dart 生态相关许可）。
