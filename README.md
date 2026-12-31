# Autonitor

<p align="center">
  <img src="assets/icon/icon.png" alt="Autonitor Logo" width="160" />
</p>

<p align="center">
  <a href="https://github.com/ShintoKosei/autonitor/actions/workflows/android-build.yml"><img alt="Build" src="https://github.com/ShintoKosei/autonitor/actions/workflows/android-build.yml/badge.svg"></a>
  <img alt="License" src="https://img.shields.io/badge/license-GPLv3-blue">
</p>

A free and open-source (FOSS) Flutter app that tracks your X (Twitter) followers and following: who followed, unfollowed, followed back, changed their profile or username, or got suspended or deactivated. Everything is stored locally on your device.

[简体中文](#简体中文)

## Features

- **Multi-account**, with cookie-based login (WebView) and a Keystore-backed credential store.
- **Relationship categories**, recomputed on every sync:
  - New follows · Followed you back · You followed back
  - Unfollowed you · You unfollowed · Mutual unfollowed · One-way unfollowed
  - Locked (Protected) · Unlocked (Public) · Temporarily restricted · Suspended · Deactivated · Recovered
- **Profile history & Work Experience** for every user: name, username, bio, location, link, avatar, banner, professional category, work experience (via `GetUserProfilesByIds`), birthday, protected and verified status. The full change list is shown, not only the latest change.
- **Username change tracking**: former usernames are kept, searchable, and resolve to the original account.
- **Sync history & Home comparison switcher**: switch the whole app to the state of any past sync (non-destructive, reversible), roll back (destructive), multi-select and delete sync records, or switch the Home category view between full cumulative and comparison against the last / any chosen snapshot.
- **Dual UI engine**: **Miuix (HyperOS 4 Liquid Glass)** by default (powered by `ChuxinNeko/flutter_miuix`) with Monet dynamic colors, switchable to **Material 3** in *Settings → General → UI Style*.
- **Scheduled background sync**: interval (min 15m), daily, weekly, monthly, or custom date via Android `AlarmManager` + headless foreground service, with battery optimization, exact alarm, and OEM ROM auto-start guidance.
- **Search** with X-style layout, recent viewed users & filters, backup / restore (database, settings, media), stat charts, and avatar/banner archive with **Trusted Circle** saving scope (local accounts union + up to 10 seed handles cached 7 days).
- **Built-in browser-fingerprint transport** (`net-rust`) & **quota-aware sync**: replaces the remote `curl_cffi` FastAPI proxy (`native` mode under *Settings → Network → API request mode*), automatically switches `GetUserProfilesByIds` to `UsersByScreenNames` on low quota/429, skips unchanged profiles within 7 days, and runs startup initialization in parallel with V1 list fetching.

## Download

Download signed APKs (`Autonitor-<version>-<abi>.apk` + `SHA256SUMS.txt`) from [GitHub Releases](https://github.com/ShintoKosei/autonitor/releases) or the latest successful `Verify and Build Android APK` workflow run. Pick `arm64-v8a` for almost every modern phone.

## Build from source

Requirements: Flutter 3.50.x, JDK 21, Android SDK + NDK, and Rust (stable) with the Android targets.

```bash
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
flutter pub get
flutter analyze
flutter test
cargo test --manifest-path net-rust/Cargo.toml

# arm64 only (fastest); omit --target-platform for all ABIs
flutter build apk --release --split-per-abi --target-platform android-arm64
```

The Gradle task `buildRustNet` cross-compiles `net-rust` for exactly the ABIs of the current build and packs `libautonitor_net.so` (about 2 MB per ABI, built with `opt-level = "z"` and thin LTO). R8 shrinking is on in release builds.

## Project layout

| Path | What |
| --- | --- |
| `lib/core` | Sync pipeline: fetching, relationship analysis, media, database updates |
| `lib/services` | X API clients, database (drift), backup / restore, native FFI transport |
| `lib/ui` | Screens |
| `net-rust` | Chrome-fingerprint HTTP transport exposed through a C ABI (`dart:ffi`) |

## 简体中文

Autonitor 是一个免费开源的 Flutter 应用，用来追踪你的 X（推特）粉丝与关注：谁关注了你、取关了你、回关了你，谁改了资料或用户名，谁被封禁或注销。所有数据都只保存在本机。

主要功能：多账号登录；**Miuix（HyperOS 4 液态玻璃）与 Material 3 双 UI 引擎**一键切换；被取关 / 我取关 / 被回关 / 我回关 / 互关双取 / 互关单取 / **锁推 / 解锁** / 受限 / 封禁 / 注销 / 恢复 等分类；每个用户的完整资料更改历史（含**工作经历**、职业、生日）；用户名更改记录与旧用户名反查；同步历史支持「切换到此历史」（不删数据、可切回）、回滚、多选删除，主页支持切换「全量累计 vs 与上次/指定快照对比」；**后台定时同步**（间隔/每天/每周/每月/自定义日期，附电池优化与国产 ROM 自启动提示）；媒体保存支持「熟人圈子」（本机多账号关注并集 + 最多 10 个种子账号 7 天缓存）；内置浏览器指纹网络层（`native` 模式）与配额感知双桶增量同步（消除 429 卡死）。

下载：到 [GitHub Releases](https://github.com/ShintoKosei/autonitor/releases) 下载 `Autonitor-<版本号>-arm64-v8a.apk`（绝大多数现代手机选 `arm64-v8a`）。

## License

This project is licensed under the [GNU General Public License v3.0 (GPLv3)](LICENSE).
