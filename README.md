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
  - Temporarily restricted · Suspended · Deactivated · Recovered
- **Profile history** for every user: name, username, bio, location, link, avatar, banner, professional category, birthday, protected and verified status. The full change list is shown, not only the latest change.
- **Username change tracking**: former usernames are kept, searchable, and resolve to the original account.
- **Sync history**: switch the whole app to the state of any past sync (non-destructive, reversible), roll back (destructive), or multi-select and delete sync records.
- **Search** with filters, backup / restore (database, settings, media), stat charts, avatar and banner archive.
- **Built-in browser-fingerprint transport** (`net-rust`): replaces the old remote `curl_cffi` FastAPI proxy. Pick `native (built-in)` under *Settings → Network → API request mode* to use the Expert / Fastest sync modes without running any server. The remote `curl_cffi` mode and plain `dio` are still available.

## Download

Release APKs are built by GitHub Actions (`Verify and Build Android APK`). Open the latest successful run and download the `autonitor-release-apks` artifact. Pick the APK for your device, `arm64-v8a` for almost every modern phone.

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

The Gradle task `buildRustNet` cross-compiles `net-rust` for exactly the ABIs of the current build and packs `libautonitor_net.so` (about 2 MB per ABI, built with `opt-level = "z"` and fat LTO). R8 shrinking is on in release builds.

## Project layout

| Path | What |
| --- | --- |
| `lib/core` | Sync pipeline: fetching, relationship analysis, media, database updates |
| `lib/services` | X API clients, database (drift), backup / restore, native FFI transport |
| `lib/ui` | Screens |
| `net-rust` | Chrome-fingerprint HTTP transport exposed through a C ABI (`dart:ffi`) |

## 简体中文

Autonitor 是一个免费开源的 Flutter 应用，用来追踪你的 X（推特）粉丝与关注：谁关注了你、取关了你、回关了你，谁改了资料或用户名，谁被封禁或注销。所有数据都只保存在本机。

主要功能：多账号登录；被取关 / 我取关 / 被回关 / 我回关 / 互关双取 / 互关单取 / 受限 / 封禁 / 注销 / 恢复 等分类；每个用户的完整资料更改历史（含职业、生日）；用户名更改记录，旧用户名可搜索并找回原账号；同步历史支持「切换到此历史」（不删数据、可切回）、回滚和多选删除；备份还原；以及内置的浏览器指纹网络层（设置 → 网络 → API 请求方式选 `native`），不再需要自建 curl_cffi 的 FastAPI 服务就能使用「专家 / 极速」同步模式。

下载：到 GitHub Actions 里最新一次成功的构建，下载 `autonitor-release-apks`，大多数手机选 `arm64-v8a`。

## License

This project is licensed under the [GNU General Public License v3.0 (GPLv3)](LICENSE).
