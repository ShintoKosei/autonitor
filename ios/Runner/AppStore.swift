import SwiftUI

/// One UI projection of the Dart container. Persistence, account resolution and
/// sync rules live in the core. Commands never pass UI objects across the bridge.
@available(iOS 26.0, *)
@MainActor
final class AppStore: ObservableObject, @preconcurrency CoreEvents {
  private let core: NativeCoreProtocol
  let schedule: ScheduleCoordinator
  @Published private(set) var snapshot: CoreSnapshot?
  @Published private(set) var session = NativeSession(status: .idle, stage: "")
  @Published private(set) var isBusy = false
  @Published private(set) var revision = 0
  @Published private(set) var startupFailed = false
  @Published var errorMessage: String?
  @Published private(set) var transfer: NativeTransfer?

  private var pendingRefresh = false
  private var sessionVersion = 0

  init(core: NativeCoreProtocol, wakeups: ScheduleWakeups? = nil) {
    self.core = core
    schedule = ScheduleCoordinator(core: core, wakeups: wakeups ?? SystemScheduleWakeups())
  }

  var active: NativePerson? {
    snapshot?.accounts.first { $0.id == snapshot?.activeId }
  }

  var isSyncing: Bool {
    switch session.status {
    case .running, .pausing, .paused, .stopping: true
    default: false
    }
  }

  var language: AppLanguage { snapshot?.preferences.language ?? .system }
  var accent: AppAccent { snapshot?.preferences.accent ?? .defaultThemeColor }

  var appearance: ColorScheme? {
    switch snapshot?.preferences.appearance {
    case .light: .light
    case .dark: .dark
    default: nil
    }
  }

  func ready() {
    Task { await refresh() }
    Task { await schedule.coreReady() }
  }

  func scheduleChanged(schedule: NativeSchedule) {
    self.schedule.claimed(schedule)
  }

  func transferChanged(progress: NativeTransfer) {
    if transfer != nil { transfer = progress }
  }

  func sessionChanged(session update: NativeSession) {
    sessionVersion &+= 1
    session = update
    if !isSyncing && update.status != .idle {
      Task { await refresh() }
    }
  }

  func refresh() async {
    guard !isBusy else {
      pendingRefresh = true
      return
    }
    startupFailed = false
    do {
      try await update { try await core.snapshot() }
    } catch {
      if snapshot == nil {
        startupFailed = true
        print("Autonitor: core snapshot unavailable")
      } else {
        errorMessage = error.localizedDescription
      }
    }
  }

  func checkStartup() async {
    try? await Task.sleep(for: .seconds(12))
    if !Task.isCancelled && snapshot == nil { startupFailed = true }
  }

  private func perform<T>(_ operation: () async throws -> T) async throws -> T {
    guard !isBusy else { throw CoreFailure(code: "busy", language: language) }
    isBusy = true
    defer {
      isBusy = false
      if pendingRefresh {
        pendingRefresh = false
        Task { await refresh() }
      }
    }
    do { return try await operation() }
    catch { throw CoreFailure(error, language: language) }
  }

  private func update(invalidate: Bool = false, _ operation: () async throws -> CoreSnapshot) async throws {
    let version = sessionVersion
    let value = try await perform(operation)
    let changed = snapshot?.activeId != value.activeId || snapshot?.lastUpdate != value.lastUpdate
      || snapshot?.viewingRun != value.viewingRun
    snapshot = value
    schedule.language = value.preferences.language
    if version == sessionVersion { session = value.session }
    if changed || invalidate { revision &+= 1 }
  }

  func selectAccount(_ id: String) async throws {
    try await update { try await core.selectAccount(id: id) }
  }

  func returnToLatest(owner: String) async {
    do { try await update { try await core.returnToLatest(ownerId: owner) } }
    catch { errorMessage = error.localizedDescription }
  }

  func addAccount(_ cookie: String) async throws {
    try await update { try await core.addAccount(cookie: cookie) }
  }

  func runs(owner: String) async throws -> [NativeRun] {
    try await read(owner: owner) { try await $0.runs(ownerId: owner) }
  }

  func compare(owner: String, from: String?) async throws -> NativeComparison {
    try await read(owner: owner) { try await $0.compareRuns(ownerId: owner, fromId: from) }
  }

  func changeRuns(owner: String, change: RunChange) async throws {
    guard active?.id == owner else { throw CoreFailure(code: "account_changed", language: language) }
    try await update(invalidate: true) {
      try await core.changeRuns(ownerId: owner, operation: change.operation,
                                runIds: change.ids, expectedLatest: change.latest)
    }
  }

  func refreshAccounts() async throws -> [String] {
    var failed: [String] = []
    try await update {
      let response = try await core.refreshAccounts()
      failed = response.failedIds
      return response.snapshot
    }
    return failed
  }

  func removeAccount(_ id: String, defaults: UserDefaults = .standard) async throws {
    try await update { try await core.removeAccount(id: id) }
    RecentSearches(owner: id, defaults: defaults).clear()
    PageBookmark.clear(owner: id, defaults: defaults)
  }

  func replaceCookie(_ cookie: String, for id: String) async throws {
    try await update { try await core.replaceCookie(id: id, cookie: cookie) }
  }

  func accountCookie(_ id: String) async throws -> String {
    try await perform { try await core.accountCookie(id: id) }
  }

  func recentPeople(owner: String, ids: [String]) async throws -> [NativePerson] {
    try await read(owner: owner) { try await $0.recentPeople(ownerId: owner, ids: ids) }
  }

  func people(_ request: PeopleRequest) async throws -> PeoplePage {
    try await read(owner: request.ownerId) { try await $0.people(request: request) }
  }

  // Owner-scoped reads can overlap, but stale results must never cross accounts
  // or outlive the data revision from which the screen was opened.
  private func read<T>(owner: String, _ operation: (NativeCoreProtocol) async throws -> T) async throws -> T {
    guard active?.id == owner else { throw CoreFailure(code: "account_changed", language: language) }
    let version = revision
    do {
      let result = try await operation(core)
      try Task.checkCancellation()
      guard version == revision, active?.id == owner else { throw CancellationError() }
      return result
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      throw CoreFailure(error, language: language)
    }
  }

  func profile(owner: String, id: String, handle: String? = nil) async throws -> NativeProfile {
    try await read(owner: owner) {
      try await $0.profile(ownerId: owner, userId: id, handle: handle)
    }
  }

  func changes(owner: String, id: String) async throws -> [NativePerson] {
    try await read(owner: owner) {
      try await $0.profileChanges(ownerId: owner, userId: id)
    }
  }

  func history(owner: String, id: String, page: Int64) async throws -> NativeProfilePage {
    try await read(owner: owner) {
      try await $0.profileHistory(ownerId: owner, userId: id, page: page)
    }
  }

  func metric(owner: String, id: String, field: String) async throws -> [NativeSample] {
    try await read(owner: owner) {
      try await $0.profileMetric(ownerId: owner, userId: id, field: field)
    }
  }

  func save(_ preferences: NativePreferences) async throws {
    try await update { try await core.savePreferences(preferences: preferences) }
  }

  func start(owner: String, plan: SyncPlan) async throws {
    try await perform { try await core.startSync(ownerId: owner, plan: plan) }
  }

  func togglePause() async throws {
    try await perform { try await core.togglePause() }
  }

  /// A sheet can outlive the run it was showing. Never dismiss a newer
  /// result or interrupt a running worker when the user closes this one.
  func acknowledge(_ displayed: NativeSession) async throws {
    guard displayed.isResult, let generation = displayed.generation,
          session.generation == generation, session.status == displayed.status else { return }
    do { try await core.acknowledgeSync(generation: generation) }
    catch { throw CoreFailure(error, language: language) }
    if session.generation == generation, session.isResult {
      sessionChanged(session: NativeSession(status: .idle, stage: "", generation: generation))
    }
  }

  func stop() async throws {
    try await perform { try await core.stopSync() }
  }
}

@available(iOS 26.0, *)
extension AppStore {
  func licenses() async throws -> [NativeLicense] {
    do { return try await core.licenses() }
    catch { throw CoreFailure(error, language: language) }
  }

  func network() async throws -> NativeNetwork {
    do { return try await core.network() }
    catch { throw CoreFailure(error, language: language) }
  }

  func saveNetwork(mode: String, endpoint: String, key: String?) async throws {
    try await update { try await core.saveNetwork(mode: mode, remoteURL: endpoint, apiKey: key) }
  }

  func saveQueries(custom: Bool, ids: [String: String]) async throws -> NativeNetwork {
    try await perform { try await core.saveQueries(custom: custom, queryIds: ids) }
  }

  func refreshQueries() async throws -> NativeNetwork {
    try await perform { try await core.refreshQueries() }
  }

  func generateIds(method: String, url: String, count: Int) async throws -> [String] {
    do { return try await core.generateIds(method: method, url: url, count: Int64(count)) }
    catch { throw CoreFailure(error, language: language) }
  }

  func logs(since: Int64, syncOwner: String? = nil) async throws -> NativeLogPage {
    do {
      if let syncOwner { return try await core.syncLogs(ownerId: syncOwner, since: since) }
      return try await core.logs(since: since)
    } catch { throw CoreFailure(error, language: language) }
  }

  func clearLogs() async throws {
    try await perform { try await core.clearLogs() }
  }

  func exportLogs() async throws -> URL {
    let path = try await perform { try await core.exportLogs() }
    return URL(fileURLWithPath: path)
  }

  func releaseLogs() async { try? await core.releaseLogs() }

  func createArchive(_ kind: ArchiveKind) async throws -> URL {
    guard transfer == nil else { throw CoreFailure(code: "busy", language: language) }
    transfer = NativeTransfer(stage: "backup", completed: 0, total: 0)
    defer { transfer = nil }
    do {
      let path = try await perform { try await core.createArchive(kind: kind) }
      return URL(fileURLWithPath: path)
    } catch let error as CoreFailure where error.code == "backup_cancelled" {
      throw CancellationError()
    }
  }

  func cancelArchive() async { try? await core.cancelArchive() }
  func releaseArchive() async { try? await core.releaseArchive() }

  func restoreArchive(_ kind: ArchiveKind, from file: URL, defaults: UserDefaults = .standard) async throws {
    guard transfer == nil else { throw CoreFailure(code: "busy", language: language) }
    transfer = NativeTransfer(stage: "preparing", completed: 0, total: 0)
    defer { transfer = nil }
    let oldOwners = snapshot?.accounts.map(\.id) ?? []
    do {
      try await update(invalidate: true) {
        try await core.restoreArchive(kind: kind, path: file.path)
      }
    } catch let error as CoreFailure where error.code == "restore_reload_failed" {
      // The old database no longer exists. Never keep using its selection.
      // Retry the read only, never replay the destructive import.
      snapshot = nil
      revision &+= 1
      await refresh()
      if snapshot == nil {
        startupFailed = true
        errorMessage = error.localizedDescription
      }
    }
    if kind == .all || kind == .database {
      for key in Set(oldOwners + (snapshot?.accounts.map(\.id) ?? [])) {
        RecentSearches(owner: key, defaults: defaults).clear()
        PageBookmark.clear(owner: key, defaults: defaults)
      }
    }
  }
}

/// The channel may carry diagnostic information. Show only known messages.
private struct CoreFailure: LocalizedError {
  let code: String
  let language: AppLanguage
  init(code: String, language: AppLanguage) {
    self.code = code
    self.language = language
  }
  init(_ error: Error, language: AppLanguage) {
    self.init(code: (error as? PigeonError)?.code ?? "core_error", language: language)
  }

  var errorDescription: String? {
    switch code {
    case "account_not_found", "account_changed":
      language.localized("Select an account and try again.")
    case "profile_not_found": language.localized("This profile isn’t in this account’s local data.")
    case "invalid_cookie", "login_required": language.localized("The login cookie is incomplete or invalid.")
    case "login_failed": language.localized("Sign-in failed. Check your connection and try again.")
    case "sync_busy": language.localized("Wait for the current sync to finish.")
    case "history_active": language.localized("Return to the latest snapshot first.")
    case "run_not_found", "stale_runs": language.localized("Sync history changed. Reload and try again.")
    case "run_protected": language.localized("The latest and currently viewed snapshots are protected.")
    case "comparison_unavailable": language.localized("At least two snapshots are needed to compare.")
    case "plan_unavailable": language.localized("This sync mode is unavailable.")
    case "invalid_request": language.localized("Check your entries and try again.")
    case "query_refresh_failed": language.localized("Couldn’t refresh the API document. Saved IDs are unchanged.")
    case "generation_failed": language.localized("Couldn’t generate IDs. Check your connection and retry.")
    case "empty_logs": language.localized("There are no logs to export.")
    case "invalid_archive": language.localized("This file isn’t a valid backup for the selected data.")
    case "backup_failed": language.localized("Couldn’t create the backup. Check available space.")
    case "restore_reload_failed":
      language.localized("Data was restored but the account list couldn’t be refreshed. Try loading again.")
    case "restore_failed": language.localized("Couldn’t restore the backup. Check the file and available space.")
    case "busy": language.localized("Another request is in progress.")
    default: language.localized("The request failed. Please try again.")
    }
  }
}
