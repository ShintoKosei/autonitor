# Autonitor

<img src="assets/icon/icon.png" align="right" width="96" height="96" alt="Autonitor Logo" />

**纯本地、开源的 X（Twitter）粉丝与关注关系追踪工具**

**简体中文** · [English](README.en.md)

基于 Flutter 与内置 Rust 浏览器指纹传输层（`net-rust`），在 Android 本机完成 X 账号的粉丝/关注增量同步、取关与回关分类、完整资料变更历史、工作经历与旧用户名追踪，以及定时后台唤醒刷新。所有数据仅保存于本地 SQLite 数据库。

![Android](https://img.shields.io/badge/Android-com.nl8526.autonitor-1A324C?logo=android&logoColor=white)
![Flutter](https://img.shields.io/badge/Flutter-3.50-02569B?logo=flutter&logoColor=white)
![Rust](https://img.shields.io/badge/net--rust-Chrome%20TLS-DEA584?logo=rust&logoColor=white)
[![Build](https://github.com/ShintoKosei/autonitor/actions/workflows/android-build.yml/badge.svg)](https://github.com/ShintoKosei/autonitor/actions/workflows/android-build.yml)
![License](https://img.shields.io/badge/License-GPLv3-blue)

<br clear="right" />

---

## 实机预览

<p align="center">
  <img src="docs/screenshots/preview.jpg" width="100%" alt="Autonitor 实机预览（首页分类 / 变更统计 / 搜索 / 关于页）" />
</p>

---

## 核心特性

- **纯本地存储与多账号管理**：基于 GPL-3.0 开源，支持多账号 WebView / Cookie 登录，凭据经 Android Keystore 加密存储，无外部服务器依赖与遥测采集。
- **精细化关系与状态分类**：每次同步自动重算 **15 类变更**（个人资料更新、新增关注、被回关、我回关、被取关、我取关、互关双取、互关单取、锁推、解锁、暂时受限、封禁、注销、恢复、其他原因）；主页支持一键切换「**全量累计**」与「**与上次/指定快照对比**」。
- **完整资料历史、工作经历与旧用户名反查**：记录昵称、用户名、简介、位置、链接、头像、横幅、职业、工作经历（`GetUserProfilesByIds`）、生日、锁推与认证状态的完整变更列表；旧用户名保留并支持搜索反查原账号。
- **纯正 Material 3 与原生动效**：基于 Material 3 + Monet 动态取色，内置 Android 系统级预测性返回、底栏 Fade-Through 切页、首页横幅/模式平滑过渡动画；个人主页与搜索页保留 X 原生排版体验，右下角采用紧凑圆形悬浮按钮。
- **可最小化同步与即时终止**：支持同步中随时返回其他页面，右下角常驻加载图标一键回到同步进度页；点击终止立即中断同步并停止后台服务。
- **后台 Isolate SQLite 与无卡顿快照对比**：数据库运行于独立后台 isolate，大库切换快照对比分片让出帧渲染并配过渡加载动画，保持界面流畅。
- **内置 `net-rust` 传输层与配额感知同步**：内置 Chrome 密码套件顺序的 `reqwest + rustls` 动态库（`dart:ffi`），无需自建 FastAPI 代理即可使用专家/极速模式；`GetUserProfilesByIds` 低配额或触发 429 时**零等待**切换至 `UsersByScreenNames`，配合 7 天未变动跳过与并行启动初始化大幅提速。
- **后台定时同步与熟人圈子媒体归档**：支持 `间隔`（最小 15 分钟）、`每天`、`每周`、`每月`、`自定义日期` 5 种周期，通过 Android `AlarmManager` + 无头 `ForegroundService` 实现关闭软件后唤醒刷新（内置电池优化、精确闹钟与国产 ROM 自启动/高耗电引导）；媒体保存新增「**熟人圈子**」（本机多账号关注并集 + 最多 10 个种子账号 7 天缓存）。

---

## 快速使用

1. **下载安装包**：前往 [Releases](https://github.com/ShintoKosei/autonitor/releases) 页面，下载已签名的 `Autonitor-<version>-arm64-v8a.apk`（绝大多数现代手机选 `arm64-v8a`，并提供 `SHA256SUMS.txt` 校验）。
2. **登录与选择网络模式**：安装后进入「账号」页通过 WebView 或导入 Cookie 登录；在「设置 → 网络 → API 请求方式」中选择 `native`（内置浏览器指纹传输，无需外部代理）。
3. **开始同步与配置定时任务**：回到主页点击右下角圆形同步按钮即可执行首次同步；如需后台自动刷新，前往「设置 → 通用 → 定时同步」开启并按提示关闭电池优化（ColorOS / HyperOS / OriginOS 等国产 ROM 请同时允许自启动与后台高耗电）。

---

<details>
<summary><strong>同步模式与接口矩阵（点击展开）</strong></summary>

| 模式 | 关系列表来源 | 资料补全接口 | 限流与回退策略 | 适用场景 |
| :--- | :--- | :--- | :--- | :--- |
| **极速 (`fastest`)** | V1 `followers/list` + `friends/list` | 跳过 GQL 补全 | V1 第 1 页失败回退 GQL | 日常快速核对关注/取关变动 |
| **快速 (`fast`)** | V1 `followers/list` + `friends/list` | 无（保留历史扩展字段） | 依赖 V1 200 人/页 | 最小请求量、最低风控风险 |
| **专家 (`expert`)** | V1 优先（并行） | `GetUserProfilesByIds`（100/批）→ `UsersByScreenNames`（150/批） | 剩余配额 `<= 2` 或 429 零等待切换；7 天内未变动直接跳过 | 获取完整 **工作经历**、职业、生日、置顶与认证状态 |

</details>

<details>
<summary><strong>架构总览（点击展开）</strong></summary>

- **Data Pipeline**：`DataProcessor` 并行编排 `XCT` / `GQL QueryID` 初始化、V1 粉丝/关注拉取与配额感知双桶补全
- **Storage**：Drift SQLite（反向 diff 历史栈，支持无损「切换到此历史」、破坏性回滚与多选删除）+ 增量媒体归档
- **Background**：`AlarmManager` + `ScheduledSyncReceiver` + `ScheduledSyncService` 无头 `FlutterEngine`

```text
┌─────────────────────────────────────────────┐         dart:ffi (C ABI)         ┌─────────────────────────────────────────┐
│  Flutter UI (lib/ui/)                       │ ───────────────────────────────► │  net-rust (libautonitor_net.so)         │
│  • Material 3 + Monet Dynamic Color         │                                  │  • reqwest + rustls (Chrome TLS order)  │
│  • X-style Profile, Search & Snapshot Diff  │ ◄─────────────────────────────── │  • Thin LTO, ~2 MB/ABI                  │
└──────────────────────┬──────────────────────┘                                  └─────────────────────────────────────────┘
                       │
                       ▼
┌─────────────────────────────────────────────┐         MethodChannel            ┌─────────────────────────────────────────┐
│  Sync & Storage (lib/core/, lib/services/)  │ ◄──────────────────────────────► │  Android Native (com/nl8526/autonitor)│
│  • Drift SQLite + Reverse-Diff History      │                                  │  • AlarmManager + Boot Receiver         │
│  • Trusted Circle + ScheduledSyncService    │                                  │  • Headless ForegroundService + SAF     │
└─────────────────────────────────────────────┘                                  └─────────────────────────────────────────┘
```

</details>

---

## 从源码构建

### 克隆仓库
```powershell
git clone https://github.com/ShintoKosei/autonitor.git
```

### 环境要求
- Flutter 3.50.x、JDK 21、Android SDK + NDK
- Rust（stable）及 Android 编译目标：`aarch64-linux-android`、`armv7-linux-androideabi`、`x86_64-linux-android`

### 测试与打包
```bash
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
flutter pub get
flutter gen-l10n
flutter analyze
flutter test
cargo test --manifest-path net-rust/Cargo.toml

# 仅编 arm64-v8a（最快）；移除 --target-platform 可编全三架构
flutter build apk --release --split-per-abi --target-platform android-arm64
```

Gradle 任务 `buildRustNet` 会按当前目标 ABI 自动交叉编译 `net-rust` 并打包 `libautonitor_net.so`（启用 `opt-level = "z"` 与 thin LTO，Release 默认开启 R8 混淆裁剪）。

---

## 隐私与安全声明

- **纯本地数据**：所有关注关系、资料快照、媒体归档与搜索历史均仅存储在您的设备本地，不连接任何第三方后端或统计服务。
- **凭据加密**：登录 Cookie 仅保存在 Android Keystore（`FlutterSecureStorage`）中；备份与导出功能**不包含** Cookie，还原后需重新登录。
- **CI 签名校验**：GitHub Actions 通过加密 Secrets 注入发布证书，产物附带 `SHA256SUMS.txt` 并执行 `apksigner verify`。

---

## 致谢与开源许可

本项目使用了以下开源项目：

- [simolus3/drift](https://github.com/simolus3/drift) — Flutter 本地 SQLite ORM（MIT）
- [seanmonstar/reqwest](https://github.com/seanmonstar/reqwest) / [rustls/rustls](https://github.com/rustls/rustls) — 内置 `net-rust` 网络与 TLS 传输层（MIT / Apache-2.0）

本项目基于 **GNU General Public License v3.0 (GPL-3.0)** 开源发布，完整条款请参阅 [LICENSE](LICENSE)。
