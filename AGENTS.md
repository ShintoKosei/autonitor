# Repository Governance & Agent Workflow (`autonitor`)

This document defines the mandatory branch protection rules, offline preflight checks, cross-repository GitHub Action validation protocol, and bilingual release-note conventions for human and automated contributors working in `ShintoKosei/autonitor`.

## 1. PR-First Branching Policy (No Direct Push to `main`)

* Never push commits directly to `main`, and never force-push or rewrite published tags (`1.0.0-pre` through `1.0.7` and subsequent releases).
* Develop every change on a short-lived topic branch named by scope:
  * `feat/<topic>` — user-facing or native `net-rust` functionality
  * `fix/<topic>` — bug fixes in Dart, Rust FFI, Android, iOS, or desktop targets
  * `ci/<topic>` — GitHub Actions workflow or toolchain updates
  * `docs/<topic>` — documentation or release-note updates
  * `chore/<topic>` — dependency maintenance, formatting, or governance updates
* Open a Pull Request targeting `main` and wait for required GitHub Actions check-runs (`Build Android APK` and `Build iOS IPA`) to succeed before merging via **Squash and merge** so `main` retains a linear, atomic commit history.
* Workflow concurrency is configured to auto-cancel superseded runs **only** on `pull_request` events (`cancel-in-progress: ${{ github.event_name == 'pull_request' }}`), ensuring `main` branch builds and `X.Y.Z` release-tag builds are never interrupted mid-publish.
* Cut release tags (`X.Y.Z`) exclusively from verified `main` commits where `pubspec.yaml` (`version: X.Y.Z+<build>`) matches `${GITHUB_REF_NAME}` and `.github/release-notes/X.Y.Z.md` is committed.

## 2. Single-Batch Local Preflight Check

Before pushing any topic branch, execute the full local verification suite in a single batched command (set `CARGO_TARGET_DIR` to an out-of-tree scratch path when testing locally so no build artifacts remain inside the repository):

```powershell
$env:CARGO_TARGET_DIR = "A:\Temp\autonitor_target"
cargo clippy --manifest-path net-rust/Cargo.toml --all-targets -- -D warnings ; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
cargo test --manifest-path net-rust/Cargo.toml ; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
flutter analyze ; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
flutter test ; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
python -c "import pathlib, yaml; [yaml.safe_load(p.read_text(encoding='utf-8')) for p in pathlib.Path('.github/workflows').glob('*.yml')]"
```

All modified text files (`*.md`, `*.yml`, `*.dart`, `*.rs`, `*.toml`) must use pure LF (`\n`) line endings (`\r` byte count equal to `0`).

## 3. Cross-Repo GitHub Action Zero Ping-Pong Protocol

`.github/workflows/ios-build.yml` consumes `ShintoKosei/apple-cross-action` (`actions/setup@v3`, `actions/build-flutter-ios@v3`, and `actions/verify@v3`) to build and verify the iOS `.ipa` on Ubuntu runners without macOS hosts. When validating an upstream `apple-cross-action` fix against `autonitor`:

1. Push the candidate toolchain fix to a topic branch (`fix/<topic>`) in `ShintoKosei/apple-cross-action` and open an upstream PR. Do not cut premature release tags or move `@v3` during iterative testing.
2. On a corresponding `autonitor` PR branch (`ci/<topic>` or `fix/<topic>`), temporarily reference `ShintoKosei/apple-cross-action/actions/<name>@fix/<topic>` (or the exact upstream commit SHA) in `.github/workflows/ios-build.yml`.
3. Iterate on the PR branches until both the upstream `apple-cross-action` CI checks and the downstream `autonitor` `Build iOS IPA` check pass completely.
4. Squash-merge the upstream `apple-cross-action` PR into one atomic commit on `main`. When cutting an upstream release, publish the signed release tag and atomically advance `@v3` after upstream release verification succeeds.
5. Restore `ShintoKosei/apple-cross-action/actions/<name>@v3` in `.github/workflows/ios-build.yml` on the `autonitor` PR branch, confirm `Build iOS IPA` passes against `@v3`, and Squash-merge the `autonitor` PR.

## 4. `fastfetch` 4-Section Bilingual Release Notes Standard

Every versioned release note file at `.github/release-notes/<version>.md` (consumed by `softprops/action-gh-release@v2` in `android-build.yml` and `ios-build.yml`) must follow the `fastfetch`-style 4-section bilingual structure with `### English` placed before `### 简体中文`:

* Avoid informal slang, hype, or internal jargon in both languages; use precise technical terminology.
* **`### English` layout**:
  * `Highlights:` — 3 to 5 concise single-line `* ...` bullets (`<= 15` words each, no file paths).
  * `Changes:` — behavioral, dependency, or build configuration updates (`* ...`).
  * `Features:` — standalone single-line `* ...` bullets; for multi-part features, use 1 plain topic bullet followed by 2 to 4 indented `  * ...` sub-bullets.
  * `Bugfixes:` — every bullet must start directly with `* Fixed ...` (no `**Bold Title**:` prefix), describe the trigger/symptom and resolution in one sentence, and end with a parenthesized scope tag, e.g. `* Fixed snapshot comparison UI freeze by moving Drift database initialization to a background isolate and yielding every 40 rows (Database / Sync, Android & iOS).`
  * Footer line: `SHA256 checksums for release assets are verified in CI and recorded in SHA256SUMS.txt and SHA256SUMS-ios.txt.`
* **`### 简体中文` layout**:
  * `核心亮点：` — 3 to 5 concise single-line `* ...` bullets (`<= 30` characters each, no file paths).
  * `变更：` — corresponding behavioral, dependency, or build configuration updates (`* ...`).
  * `新增特性：` — corresponding feature bullets (with indented `  * ...` sub-bullets for multi-part features).
  * `问题修复：` — every bullet must start directly with `* 修复 ...` (no bold title prefix), state the symptom and fix in one sentence, and end with a parenthesized scope tag, e.g. `* 修复切换快照对比时的界面卡顿问题，将 Drift 数据库初始化迁移至后台 isolate 并按每 40 条记录分片让出事件循环 (Database / Sync, Android & iOS)。`
  * Footer line: `发布产物的 SHA256 校验和已在 CI 中完成校验，并记录于 SHA256SUMS.txt 与 SHA256SUMS-ios.txt。`
