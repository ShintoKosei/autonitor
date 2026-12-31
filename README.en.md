# Autonitor

<img src="assets/icon/icon.png" align="right" width="96" height="96" alt="Autonitor Logo" />

**A local-first, open-source X (Twitter) follower & following tracker**

[简体中文](README.md) · **English**

Built with Flutter and an embedded Rust Chrome-fingerprint HTTP transport (`net-rust`), Autonitor syncs your X followers and following locally on Android—tracking unfollows, follow-backs, full profile change history, work experience, former usernames, and scheduled background refreshes in a local SQLite database.

![Android](https://img.shields.io/badge/Android-com.nl8526.autonitor-1A324C?logo=android&logoColor=white)
![Flutter](https://img.shields.io/badge/Flutter-3.50-02569B?logo=flutter&logoColor=white)
![Rust](https://img.shields.io/badge/net--rust-Chrome%20TLS-DEA584?logo=rust&logoColor=white)
[![Build](https://github.com/ShintoKosei/autonitor/actions/workflows/android-build.yml/badge.svg)](https://github.com/ShintoKosei/autonitor/actions/workflows/android-build.yml)
![License](https://img.shields.io/badge/License-GPLv3-blue)

<br clear="right" />

---

## Screenshots

<p align="center">
  <img src="docs/screenshots/preview.jpg" width="100%" alt="Autonitor Screenshots (Home / Categories / Search / About)" />
</p>

---

## Key Features

- **Local-only storage & multi-account**: GPL-3.0 licensed, supports WebView & Cookie login with Android Keystore-backed credential storage—no external servers and no telemetry.
- **Detailed relationship & status categories**: recomputes **15 categories** on every sync (profile updates, new follows, followed you back, you followed back, unfollowed you, you unfollowed, mutual unfollowed, one-way unfollowed, locked/protected, unlocked/public, temporarily restricted, suspended, deactivated, recovered, other reasons). Switch Home between **Full cumulative** and **Compare with last / chosen snapshot**.
- **Full profile history, Work Experience & username tracking**: keeps complete change history for name, handle, bio, location, link, avatar, banner, professional category, **work experience** (`GetUserProfilesByIds`), birthday, protected, and verified status. Former usernames remain searchable and resolve to the original account.
- **Pure Material 3 & native motion**: Material 3 with Monet dynamic colors, Android predictive back, Fade-Through tab transitions, and smooth Home/Search/Multi-select animations. Profile and Search pages preserve X-style layout with a compact circular FAB.
- **Minimizable sync & instant stop**: leave the sync progress screen anytime and jump back via the persistent bottom-right loading indicator; tapping Stop cancels immediately.
- **Background-isolate SQLite & smooth snapshot diff**: SQLite runs off the main isolate with chunked event-loop yielding and loading transitions so large databases never freeze on snapshot switches.
- **Built-in `net-rust` transport & quota-aware sync**: embedded `reqwest + rustls` library (`dart:ffi`) with Chrome cipher ordering—no remote FastAPI proxy required. Automatically falls back from `GetUserProfilesByIds` to `UsersByScreenNames` on low quota or HTTP 429 without stalling, skips unchanged profiles within 7 days, and parallelizes startup with V1 list fetching.
- **Scheduled background sync & Trusted Circle media archive**: supports interval (min 15m), daily, weekly, monthly, and custom date schedules via Android `AlarmManager` + headless `ForegroundService` with battery optimization, exact alarm, and OEM ROM auto-start guidance. Media archiving supports **Trusted Circle** (union of all local accounts' following + up to 10 seed handles cached 7 days).

---

## Quick Start

1. **Download**: grab signed `Autonitor-<version>-arm64-v8a.apk` (plus `SHA256SUMS.txt`) from [GitHub Releases](https://github.com/ShintoKosei/autonitor/releases). Most modern Android phones use `arm64-v8a`.
2. **Sign in & pick network mode**: open *Accounts* to log in via WebView or Cookie import, then pick `native` under *Settings → Network → API request mode*.
3. **Sync & schedule**: tap the circular sync button on Home. For background refresh while closed, enable *Settings → General → Scheduled Sync* and exempt Autonitor from battery optimization (and allow auto-start/background power usage on ColorOS, HyperOS, OriginOS, etc.).

---

<details>
<summary><strong>Sync Modes & API Matrix (click to expand)</strong></summary>

| Mode | Relationship list | Profile enrichment | Rate-limit fallback | Best for |
| :--- | :--- | :--- | :--- | :--- |
| **Fastest (`fastest`)** | V1 `followers/list` + `friends/list` | Skipped | First-page V1 fallback to GQL | Quick daily relationship checks |
| **Fast (`fast`)** | V1 `followers/list` + `friends/list` | None (preserves cached metadata) | V1 200 users/page | Lowest request volume |
| **Expert (`expert`)** | V1 first (parallel) | `GetUserProfilesByIds` (100/batch) → `UsersByScreenNames` (150/batch) | Instant switch when remaining `<= 2` or 429; 7-day skip TTL | Full **work experience**, category, birthday, pinned & verified metadata |

</details>

---

## Build from Source

Requirements: Flutter 3.50.x, JDK 21, Android SDK + NDK, and Rust (stable) with Android targets.

```bash
git clone https://github.com/ShintoKosei/autonitor.git
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
flutter pub get
flutter gen-l10n
flutter analyze
flutter test
cargo test --manifest-path net-rust/Cargo.toml

# arm64-v8a only (fastest); omit --target-platform for all ABIs
flutter build apk --release --split-per-abi --target-platform android-arm64
```

`buildRustNet` cross-compiles `net-rust` for the requested ABIs (`opt-level = "z"`, thin LTO) and bundles `libautonitor_net.so`. Release builds enable R8 shrinking by default.

---

## Privacy & Security

- All relationships, profile snapshots, media archives, and search history stay strictly on your device.
- Login cookies are stored in Android Keystore (`FlutterSecureStorage`) and are **excluded** from backups.
- GitHub Actions signs release APKs via encrypted Secrets, verifies signatures with `apksigner`, and publishes `SHA256SUMS.txt`.

---

## Acknowledgements & License

- [simolus3/drift](https://github.com/simolus3/drift) — Local SQLite ORM for Flutter (MIT)
- [seanmonstar/reqwest](https://github.com/seanmonstar/reqwest) / [rustls/rustls](https://github.com/rustls/rustls) — Embedded `net-rust` HTTP & TLS transport (MIT / Apache-2.0)

Licensed under the [GNU General Public License v3.0 (GPL-3.0)](LICENSE).
