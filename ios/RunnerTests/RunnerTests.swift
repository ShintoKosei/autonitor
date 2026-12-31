import SwiftUI
import WebKit
import XCTest
@testable import Runner

// Render only the supplied fixture in its own window, never a live account.
@available(iOS 26.0, *)
private extension XCTestCase {
  @MainActor
  func capture(_ screen: some View, name: String) async throws {
    let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
    // Screenshots are only meaningful in the foreground. Allow short system
    // interruptions to finish and restore the original idle timer after capture.
    let idleDisabled = UIApplication.shared.isIdleTimerDisabled
    UIApplication.shared.isIdleTimerDisabled = true
    defer { UIApplication.shared.isIdleTimerDisabled = idleDisabled }
    let original = scene.keyWindow
    let window = UIWindow(windowScene: scene)
    defer {
      window.isHidden = true
      original?.makeKeyAndVisible()
    }

    window.rootViewController = UIHostingController(rootView: screen)
    window.makeKeyAndVisible()
    try await Task.sleep(for: .milliseconds(700))
    let deadline = ContinuousClock.now + .seconds(12)
    while scene.activationState != .foregroundActive, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(200))
    }
    guard scene.activationState == .foregroundActive else {
      XCTFail("Bring the app to the foreground to capture \(name)")
      return
    }
    window.layoutIfNeeded()
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
      XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true),
                    "Could not render \(name) in the device window")
    }
    let attachment = XCTAttachment(image: image)
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }
}

@available(iOS 26.0, *)
final class RunnerTests: XCTestCase {
  func testLogRotationAndClear() {
    var log = LogWindow()
    log.append(NativeLogPage(first: 0, next: 2, lines: ["a", "b"]))
    log.append(NativeLogPage(first: 1, next: 3, lines: ["c"]))
    XCTAssertEqual(log.lines, ["b", "c"])
    XCTAssertEqual(log.rowIDs(newestFirst: true), [2, 1])
    XCTAssertEqual(log.rowIDs(newestFirst: false), [1, 2])
    log.append(NativeLogPage(first: 8, next: 10, lines: ["d", "e"]))
    XCTAssertEqual(log.lines, ["d", "e"])
    log.append(NativeLogPage(first: 11, next: 11, lines: []))
    log.append(NativeLogPage(first: 8, next: 10, lines: ["d", "e"]))
    XCTAssertTrue(log.lines.isEmpty)
    XCTAssertEqual(log.first, 11)
  }

  @MainActor
  func testNetworkSettingsAndCredentials() async throws {
    let store = AppStore(core: FixtureCore())
    let config = try await store.network()
    let codec = CorePigeonCodec.shared
    XCTAssertEqual(codec.decode(codec.encode(config)) as? NativeNetwork, config)
    var remote = config
    remote.mode = "curl_cffi"
    remote.hasKey = true
    remote.remoteURL = "https://example.invalid/fetch"
    var draft = HTTPDraft(remote)
    XCTAssertTrue(draft.complete)
    XCTAssertNil(draft.submittedKey)
    draft.endpoint = "https://other.invalid/fetch"
    XCTAssertFalse(draft.complete)
    draft.key = "fixture"
    XCTAssertEqual(draft.submittedKey, "fixture")
    draft.key = ""
    draft.clearKey = true
    draft.mode = "native"
    XCTAssertTrue(draft.complete)
    XCTAssertEqual(draft.submittedKey, "")
  }

  @MainActor
  func testMediaScopeAndPackageLicenses() async throws {
    let core = FixtureCore()
    let snapshot = try await core.snapshot()
    let codec = CorePigeonCodec.shared
    for scope in MediaScope.allCases {
      var preferences = snapshot.preferences
      preferences.scope = scope
      XCTAssertEqual(codec.decode(codec.encode(preferences)) as? NativePreferences, preferences)
    }
    var notices = try await core.licenses()
    notices.append(NativeLicense(packages: [], text: "Ungrouped notice"))
    let packages = PackageNotices.index(notices)
    XCTAssertEqual(packages.count, 3)
    XCTAssertEqual(packages.first { $0.id == "fixture_a" }?.texts, ["Shared notice", "Additional notice"])
    XCTAssertEqual(packages.first { $0.id == "fixture_b" }?.texts, ["Shared notice"])
    XCTAssertTrue(packages.contains { $0.texts == ["Ungrouped notice"] })
  }

  @MainActor
  func testLocalizedAppearance() async throws {
    XCTAssertNil(AppAccent.defaultThemeColor.tint)
    for accent in AppAccent.allCases where accent != .defaultThemeColor {
      let tint = UIColor(try XCTUnwrap(accent.tint))
      let light = tint.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
      let dark = tint.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
      XCTAssertNotEqual(light, dark, "Missing adaptive tint for \(accent)")
    }
    let languages: [(AppLanguage, String)] = [
      (.english, "Settings"), (.simplifiedChinese, "设置"), (.traditionalChinese, "設定"),
    ]
    for (language, expected) in languages {
      let store = AppStore(core: FixtureCore(language: language, accent: .purple))
      await store.refresh()
      XCTAssertEqual(store.language.localized("Settings"), expected)
      XCTAssertEqual(store.accent, .purple)
      let screen = NativeTabs(selected: .settings).environmentObject(store)
      try await capture(screen.environment(\.colorScheme, language == .english ? .dark : .light),
                        name: "Locale-\(language)")
    }
  }

  @MainActor
  func testSettingsLayout() async throws {
    var didReadLogs = false
    let store = AppStore(core: FixtureCore(onReadLogs: { didReadLogs = true }))
    await store.refresh()
    for pane in NetworkPane.allCases {
      try await capture(NavigationStack { NetworkPreferences(pane: pane) }.environmentObject(store),
                        name: "Tools-\(pane)")
    }
    try await capture(NavigationStack { LogViewer() }.environmentObject(store), name: "Tools-Logs")
    XCTAssertTrue(didReadLogs, "The initial log read must not depend on scene activation")
    try await capture(NavigationStack { BackupPreferences() }.environmentObject(store), name: "Tools-Backup")
    try await capture(NavigationStack { MediaPreferences() }.environmentObject(store), name: "Tools-Media")
    try await capture(NavigationStack { AccentPreferences() }.environmentObject(store), name: "Tools-Accent")
    try await capture(NavigationStack { AboutPreferences() }.environmentObject(store), name: "Tools-About")
    try await capture(NavigationStack { LicenseList() }.environmentObject(store), name: "Tools-Licenses")
  }

  @MainActor
  func testStagingAndRestore() async throws {
    let fm = FileManager.default
    let url = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
    let data = Data("{}".utf8)
    try data.write(to: url)
    defer { try? fm.removeItem(at: url) }
    let staged = try SettingsImport.stage(url, extension: "json")
    defer { staged.discard() }
    XCTAssertNotEqual(staged.url, url)
    XCTAssertEqual(staged.url.lastPathComponent, "source.json")
    XCTAssertTrue(staged.url.deletingLastPathComponent().lastPathComponent.hasPrefix("autonitor_import_"))
    XCTAssertEqual(try Data(contentsOf: staged.url), data)
    let store = AppStore(core: FixtureCore())
    await store.refresh()
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let revision = store.revision
    try await store.restoreArchive(.config, from: staged.url, defaults: defaults)
    XCTAssertGreaterThan(store.revision, revision)
    XCTAssertNil(store.transfer)
    staged.discard()
    XCTAssertFalse(fm.fileExists(atPath: staged.url.deletingLastPathComponent().path))
    XCTAssertEqual(try Data(contentsOf: url), data)
    do {
      _ = try await store.createArchive(.all)
      XCTFail("The fixture rejects exports")
    } catch {
      XCTAssertNil(store.transfer)
    }
  }

  /// Exercise the real tab, navigation bar, search role and system form in
  /// one device window. Only the empty fixture is attached to the result.
  @MainActor
  func testTabLayout() async throws {
    let store = AppStore(core: FixtureCore())
    await store.refresh()
    XCTAssertNotNil(store.snapshot)
    for tab in NativeTabs.Destination.allCases {
      let screen = NativeTabs(selected: tab).environmentObject(store)
      try await capture(screen, name: "Tab-\(tab)")
    }
  }
}

@available(iOS 26.0, *)
final class LoginBrowserTests: XCTestCase {
  private let required = ["auth_token", "ct0", "twid"]

  @MainActor
  private func seed(
    _ browser: LoginBrowser, _ name: String, _ value: String, domain: String
  ) async throws {
    let cookie = try XCTUnwrap(HTTPCookie(properties: [
      .domain: domain, .path: "/", .name: name, .value: value, .secure: "TRUE"
    ]))
    await browser.webView.configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
  }

  @MainActor
  private func assertIncomplete(_ browser: LoginBrowser, line: UInt = #line) async {
    do {
      _ = try await browser.sessionHeader(required: required)
      XCTFail("Expected an incomplete session to be rejected", line: line)
    } catch {}
  }

  @MainActor
  func testExplicitSessionReadAfterFailedNavigation() async throws {
    let browser = LoginBrowser(startURL: nil)
    XCTAssertFalse(browser.webView.configuration.websiteDataStore.isPersistent)
    try await seed(browser, "auth_token", "sample", domain: ".x.com")
    try await seed(browser, "ct0", "sample==", domain: "x.com")
    try await seed(browser, "twid", "u%3D42", domain: ".x.com")
    try await seed(browser, "unrelated", "ignored", domain: "example.org")

    browser.webView(browser.webView, didFailProvisionalNavigation: nil,
                    withError: URLError(.notConnectedToInternet))
    XCTAssertTrue(browser.failed)
    XCTAssertNil(browser.webView.url)
    let header = try await browser.sessionHeader(required: required)
    // Cookie store enumeration order is unspecified. Avoid printing the header.
    let fields = header.components(separatedBy: "; ").sorted()
    XCTAssertTrue(fields == ["auth_token=sample", "ct0=sample==", "twid=u%3D42"])
    let other = LoginBrowser(startURL: nil)
    XCTAssertFalse(browser.webView.configuration.websiteDataStore ===
                   other.webView.configuration.websiteDataStore)
    await assertIncomplete(other)
  }

  @MainActor
  func testGuestAndForeignCookiesCannotCompleteLogin() async throws {
    let browser = LoginBrowser(startURL: nil)
    try await seed(browser, "guest_id", "placeholder", domain: ".x.com")
    await assertIncomplete(browser)
    try await seed(browser, "auth_token", "sample", domain: "x.com")
    try await seed(browser, "twid", "u%3D42", domain: ".x.com")
    for domain in ["api.x.com", "notx.com", "x.com.example.org"] {
      try await seed(browser, "ct0", "ignored", domain: domain)
    }
    await assertIncomplete(browser)
    // A late cookie must be visible on the very next explicit check.
    try await seed(browser, "ct0", "sample", domain: ".x.com")
    _ = try await browser.sessionHeader(required: required)
  }

  @MainActor
  func testInterruptedRedirectPreservesPageAndSession() async throws {
    let browser = LoginBrowser(startURL: nil)
    for name in required {
      try await seed(browser, name, "placeholder", domain: ".x.com")
    }
    browser.webView(browser.webView, didFailProvisionalNavigation: nil,
                    withError: NSError(domain: "WebKitErrorDomain", code: 102))
    XCTAssertFalse(browser.failed)
    XCTAssertTrue(browser.redirectInterrupted)
    _ = try await browser.sessionHeader(required: required)
    browser.webView(browser.webView, didStartProvisionalNavigation: nil)
    XCTAssertFalse(browser.redirectInterrupted)
  }

  @MainActor
  func testCancelledNavigationDoesNotChangeFailureState() async {
    let browser = LoginBrowser(startURL: nil)
    browser.webView(browser.webView, didFailProvisionalNavigation: nil,
                    withError: URLError(.cancelled))
    XCTAssertFalse(browser.failed)
    browser.webView(browser.webView, didFailProvisionalNavigation: nil,
                    withError: URLError(.timedOut))
    browser.webView(browser.webView, didFail: nil, withError: URLError(.cancelled))
    XCTAssertTrue(browser.failed)
  }
}

private struct FixtureCore: NativeCoreProtocol {
  var language = AppLanguage.system
  var accent = AppAccent.defaultThemeColor
  var owner: NativePerson? = nil
  var lastUpdate: String? = nil
  var viewingRun: String? = nil
  var profileData: NativeProfile? = nil
  var samples: [NativeSample] = []
  var onReadLogs: (() -> Void)? = nil
  var onAcknowledge: ((Int64) -> Void)? = nil
  var session = NativeSession(status: .idle, stage: "")
  var schedule: ScheduleStub? = nil
  var fetch: (PeopleRequest) async throws -> PeoplePage = { _ in throw Unexpected.command }

  func snapshot() async throws -> CoreSnapshot {
    CoreSnapshot(
      accounts: owner.map { [$0] } ?? [], loginCookieNames: [], activeId: owner?.id,
      preferences: NativePreferences(
        language: language, accent: accent,
        appearance: .system, saveAvatars: true, saveBanners: false, quality: .low,
        scope: .trustedCircle, seedHandles: ["example", "local_sample"], seedLimit: 10),
      plan: .fast, availablePlans: [.fast], lastUpdate: lastUpdate, viewingRun: viewingRun, counts: [:],
      session: session
    )
  }

  enum Unexpected: Error { case command }
  func runs(ownerId: String) async throws -> [NativeRun] {
    guard ownerId == owner?.id else { throw Unexpected.command }
    return (0...4).map {
      NativeRun(id: "SAMPLE-\(5 - $0)", timestampMs: 1_793_000_000_000 - Int64($0) * 86400000, status: 1)
    }
  }
  func compareRuns(ownerId: String, fromId: String?) async throws -> NativeComparison {
    NativeComparison(fromId: fromId ?? "SAMPLE-4", toId: "SAMPLE-5", counts: ["gained_followers": 82])
  }
  func changeRuns(ownerId: String, operation: RunOperation, runIds: [String],
                  expectedLatest: String) async throws -> CoreSnapshot { throw Unexpected.command }
  func refreshAccounts() async throws -> NativeRefresh {
    NativeRefresh(snapshot: try await snapshot(), failedIds: [])
  }
  func removeAccount(id: String) async throws -> CoreSnapshot { throw Unexpected.command }
  func replaceCookie(id: String, cookie: String) async throws -> CoreSnapshot { throw Unexpected.command }
  func accountCookie(id: String) async throws -> String { throw Unexpected.command }
  func recentPeople(ownerId: String, ids: [String]) async throws -> [NativePerson] {
    guard let owner, owner.id == ownerId else { throw Unexpected.command }
    return ids.map { id in
      var person = owner
      person.id = id
      return person
    }
  }
  func selectAccount(id: String) async throws -> CoreSnapshot { throw Unexpected.command }
  func returnToLatest(ownerId: String) async throws -> CoreSnapshot { throw Unexpected.command }
  func addAccount(cookie: String) async throws -> CoreSnapshot { throw Unexpected.command }
  func loadSchedule() async throws -> NativeSchedule { schedule?.value ?? ScheduleStub.disabled }
  func saveSchedule(schedule draft: NativeSchedule) async throws -> NativeSchedule {
    guard let schedule else { throw Unexpected.command }
    schedule.value = draft
    return draft
  }
  func runScheduledSync(requestId: String) async throws -> NativeSchedule {
    guard let schedule else { throw Unexpected.command }
    schedule.requests.append(requestId)
    return try await schedule.run()
  }
  func expireScheduledSync(requestId: String) async throws { schedule?.expired.append(requestId) }

  func network() async throws -> NativeNetwork {
    let ids = ["Followers": "exampleID", "Following": "sampleID"]
    return NativeNetwork(mode: "native", remoteURL: "", hasKey: false, custom: false,
                         operations: ids.keys.sorted(), queryIds: ids, customIds: ids, defaults: ids)
  }
  func saveNetwork(mode: String, remoteURL: String, apiKey: String?) async throws -> CoreSnapshot {
    throw Unexpected.command
  }
  func saveQueries(custom: Bool, queryIds: [String: String]) async throws -> NativeNetwork {
    throw Unexpected.command
  }
  func refreshQueries() async throws -> NativeNetwork { throw Unexpected.command }
  func generateIds(method: String, url: String, count: Int64) async throws -> [String] {
    guard (1...50).contains(count) else { throw Unexpected.command }
    return Array(repeating: "fixture", count: Int(count))
  }
  func licenses() async throws -> [NativeLicense] {
    [NativeLicense(packages: ["fixture_a", "fixture_b"], text: "Shared notice"),
     NativeLicense(packages: ["fixture_a"], text: "Additional notice")]
  }
  func logs(since: Int64) async throws -> NativeLogPage {
    onReadLogs?()
    let lines = ["[I] Local data loaded", "[I] Refresh complete", "[W] Example warning"]
    return NativeLogPage(first: 0, next: 3, lines: Array(lines.dropFirst(Int(since))))
  }
  func syncLogs(ownerId: String, since: Int64) async throws -> NativeLogPage {
    guard ownerId == owner?.id else { throw Unexpected.command }
    let lines = ["Preparing", "Received 20 profiles", "Saved 20 profiles"]
    return NativeLogPage(first: 0, next: 3, lines: Array(lines.dropFirst(Int(since))))
  }
  func clearLogs() async throws { throw Unexpected.command }
  func exportLogs() async throws -> String { throw Unexpected.command }
  func releaseLogs() async throws {}
  func createArchive(kind: ArchiveKind) async throws -> String { throw Unexpected.command }
  func restoreArchive(kind: ArchiveKind, path: String) async throws -> CoreSnapshot { try await snapshot() }
  func cancelArchive() async throws {}
  func releaseArchive() async throws {}
  func savePreferences(preferences: NativePreferences) async throws -> CoreSnapshot {
    throw Unexpected.command
  }
  func people(request: PeopleRequest) async throws -> PeoplePage { try await fetch(request) }
  func profile(ownerId: String, userId: String, handle: String?) async throws -> NativeProfile {
    guard let profileData, ownerId == owner?.id,
          handle == profileData.person.handle || userId == profileData.person.id else {
      throw Unexpected.command
    }
    return profileData
  }
  func profileChanges(ownerId: String, userId: String) async throws -> [NativePerson] {
    [try await profile(ownerId: ownerId, userId: userId, handle: nil).person]
  }
  func profileHistory(ownerId: String, userId: String, page: Int64) async throws -> NativeProfilePage {
    var item = try await profile(ownerId: ownerId, userId: userId, handle: nil)
    item.runId = "SAMPLE-\(page)"
    item.timestampMs = item.person.change?.timestampMs
    return NativeProfilePage(profiles: [item], page: page, pageCount: 5, totalCount: 81)
  }
  func profileMetric(ownerId: String, userId: String, field: String) async throws -> [NativeSample] {
    samples
  }
  func startSync(ownerId: String, plan: SyncPlan) async throws { throw Unexpected.command }
  func togglePause() async throws { throw Unexpected.command }
  func stopSync() async throws { throw Unexpected.command }
  func acknowledgeSync(generation: Int64) async throws {
    guard let onAcknowledge else { throw Unexpected.command }
    onAcknowledge(generation)
  }
}

@available(iOS 26.0, *)
final class PeopleTests: XCTestCase {
  private let owner = NativePerson(
    id: "fixture", name: "Example", handle: "example", isFollower: false, isFollowing: false,
    isVerified: false, isProtected: false, isAutomated: false, badge: .none)

  private func query(_ category: String? = "followers") -> PeopleRequest {
    PeopleRequest(ownerId: owner.id, text: "", following: .all, follower: .all,
                  verified: .all, page: 1, category: category)
  }

  @MainActor
  func testRecentSearchesAndCriteria() async throws {
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let history = RecentSearches(owner: owner.id, defaults: defaults)
    let other = RecentSearches(owner: "other", defaults: defaults)
    for i in 0..<30 { history.record("  \(i) ", person: String(i)) }
    history.record("21", person: "21")
    history.record(" ")
    XCTAssertEqual(history.terms.count, 20)
    XCTAssertEqual(history.ids.count, 12)
    XCTAssertEqual(history.terms.first, "21")
    XCTAssertEqual(history.ids.first, "21")
    XCTAssertEqual(Set(history.terms).count, 20)
    XCTAssertEqual(Set(history.ids).count, 12)
    XCTAssertTrue(other.ids.isEmpty && other.terms.isEmpty)
    other.record("keep", person: "kept")
    history.remove(term: "21")
    history.remove(person: "21")
    XCTAssertEqual(history.terms.first, "29")
    XCTAssertEqual(history.ids.first, "29")
    history.clear()
    XCTAssertEqual(other.ids, ["kept"])
    XCTAssertTrue(history.ids.isEmpty && history.terms.isEmpty)

    var filters = PeopleFilters()
    XCTAssertEqual(filters.search.fields, [.restId, .screenName, .name])
    filters.fields = [.location, .bio]
    XCTAssertFalse(filters.hasPredicates)
    filters.protection = .no
    filters.statuses = [.deactivated, .normal]
    XCTAssertTrue(filters.hasPredicates)
    XCTAssertEqual(filters.search.fields, [.bio, .location])
    XCTAssertEqual(filters.search.protectedOnly, .no)
    XCTAssertEqual(filters.search.statuses, [.normal, .deactivated])
  }

  @MainActor
  func testHistoryAndSearchCodec() throws {
    let codec = CorePigeonCodec.shared
    var request = query(nil)
    request.filters = NativeSearch(fields: [.screenName, .location], protectedOnly: .yes,
                                   statuses: [.suspended, .deactivated])
    let search = try XCTUnwrap(codec.decode(codec.encode(request)) as? PeopleRequest)
    XCTAssertEqual(search, request)
    var report = query("gained_followers")
    report.comparison = NativeComparison(fromId: "one", toId: "two", counts: ["gained_followers": 81])
    let comparison = try XCTUnwrap(codec.decode(codec.encode(report)) as? PeopleRequest)
    XCTAssertEqual(comparison, report)
  }

  @MainActor
  func testComparisonBookmarksAndOwner() async throws {
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = AppStore(core: FixtureCore(owner: owner))
    await store.refresh()
    let live = query("profile_update")
    var compared = live
    compared.comparison = try await store.compare(owner: owner.id, from: nil)
    XCTAssertEqual(compared.comparison?.counts["gained_followers"], 82)
    func bookmark(_ request: PeopleRequest) throws -> PageBookmark {
      try XCTUnwrap(PageBookmark(request, snapshot: store.snapshot, defaults: defaults))
    }
    try bookmark(live).save(5)
    try bookmark(compared).save(2)
    XCTAssertEqual(try bookmark(live).page, 5)
    XCTAssertEqual(try bookmark(compared).page, 2)
    compared.comparison?.fromId = "SAMPLE-2"
    XCTAssertEqual(try bookmark(compared).page, 1)
    var other = live
    other.ownerId += "2"
    try bookmark(other).save(3)
    PageBookmark.clear(owner: owner.id, defaults: defaults)
    XCTAssertEqual(try bookmark(other).page, 3)
    XCTAssertEqual(try bookmark(live).page, 1)
    do {
      _ = try await store.compare(owner: "other", from: nil)
      XCTFail("A stale owner cannot start a comparison.")
    } catch { XCTAssertFalse(store.isBusy) }
  }

  @MainActor
  func testParityLayout() async throws {
    let store = AppStore(core: FixtureCore(owner: owner, lastUpdate: "2026-10-01T03:25:00Z"))
    await store.refresh()
    let failures = try await store.refreshAccounts()
    XCTAssertTrue(failures.isEmpty)
    try await capture(NativeTabs(selected: .home).environmentObject(store), name: "Parity-Home")
    try await capture(NativeTabs(selected: .accounts).environmentObject(store), name: "Parity-Accounts")
    try await capture(RunHistory(owner: owner.id, mode: .manage) { _ in }.environmentObject(store),
                      name: "Parity-History")
    try await capture(PeopleFilterForm(draft: PeopleFilters()) { _ in }, name: "Parity-Filters")
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let history = RecentSearches(owner: owner.id, defaults: defaults)
    history.record("Sample", person: "example")
    try await capture(AppScreen(title: "Search") {
      RecentSearchView(history: history) { _ in }
    }.environmentObject(store), name: "Parity-Recents")
  }

  @MainActor
  func testDirectJumpResumeIsolationAndRetry() async throws {
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var requests = [Int64]()
    var lastPage: Int64 = 12
    var fail = false
    let core = FixtureCore(owner: owner, lastUpdate: "one", fetch: { request in
      requests.append(request.page)
      if fail { throw FixtureCore.Unexpected.command }
      let page = min(lastPage, request.page)
      var row = self.owner
      row.id = String(page)
      return PeoplePage(people: [row], hasMore: page < lastPage, page: page,
                        totalCount: lastPage * 20, pageCount: lastPage)
    })
    let store = AppStore(core: core)
    await store.refresh()
    func open(_ category: String? = "followers") -> PeoplePager {
      PeoplePager(request: query(category), store: store, defaults: defaults)
    }
    let pager = open()
    await pager.loadPending()
    pager.go(to: 0)
    pager.go(to: 13)
    XCTAssertNil(pager.pending)
    pager.go(to: 5)
    pager.go(to: 6)
    await pager.loadPending()
    XCTAssertEqual(requests, [1, 5])
    XCTAssertEqual(pager.people.map(\.id), ["5"])
    let reopened = open()
    await reopened.loadPending()
    await reopened.loadPending()
    XCTAssertEqual(requests, [1, 5, 5])
    XCTAssertEqual(open("following").pending, 1)
    XCTAssertEqual(open(nil).pending, 1)
    var other = query()
    other.ownerId = "someone-else"
    XCTAssertEqual(PeoplePager(request: other, store: store, defaults: defaults).pending, 1)

    fail = true
    reopened.go(to: 6)
    await reopened.loadPending()
    XCTAssertNotNil(reopened.failure)
    XCTAssertEqual(reopened.people.map(\.id), ["5"])
    XCTAssertEqual(open().pending, 5)
    fail = false
    reopened.retry()
    await reopened.loadPending()
    XCTAssertNil(reopened.failure)
    XCTAssertEqual(open().pending, 6)
    lastPage = 3
    await open().loadPending()
    XCTAssertEqual(open().pending, 3)

    let changes = open("new_followers_following")
    await changes.loadPending()
    changes.go(to: 2)
    await changes.loadPending()
    XCTAssertEqual(open("new_followers_following").pending, 2)
    var next = core
    next.lastUpdate = "two"
    let updated = AppStore(core: next)
    await updated.refresh()
    XCTAssertEqual(PeoplePager(request: query("new_followers_following"), store: updated,
                               defaults: defaults).pending, 1)
    XCTAssertEqual(PeoplePager(request: query(), store: updated, defaults: defaults).pending, 3)
    next.viewingRun = "archived"
    let archived = AppStore(core: next)
    await archived.refresh()
    let history = PeoplePager(request: query(), store: archived, defaults: defaults)
    XCTAssertEqual(history.pending, 1)
    await history.loadPending()
    XCTAssertEqual(open().pending, 3)
  }

  @MainActor
  func testPageInputAndIncrementalSearch() async throws {
    for entry in ["", "0", "-5", "2.4", "13", "999999999999999999999"] {
      XCTAssertNil(AppPageControls.target(entry, pages: 12))
    }
    XCTAssertEqual(AppPageControls.target(" 5 ", pages: 12), 5)
    var second = owner
    second.id = "2"
    let store = AppStore(core: FixtureCore(owner: owner, fetch: { request in
      PeoplePage(people: request.page == 1 ? [self.owner] : [self.owner, second],
                 hasMore: request.page == 1, page: request.page)
    }))
    await store.refresh()
    let pager = PeoplePager(request: query(nil), store: store)
    await pager.loadPending()
    pager.go(to: 3)
    XCTAssertNil(pager.pending)
    pager.go(to: 2)
    await pager.loadPending()
    XCTAssertEqual(pager.people.map(\.id), [owner.id, "2"])
    pager.go(to: 3)
    XCTAssertNil(pager.pending)
  }

  @MainActor
  func testCancelledPageCannotMoveBookmark() async throws {
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let started = expectation(description: "Second page requested")
    var lateReply: CheckedContinuation<PeoplePage, Never>?
    let store = AppStore(core: FixtureCore(owner: owner, fetch: { request in
      if request.page == 2 {
        return await withCheckedContinuation {
          lateReply = $0
          started.fulfill()
        }
      }
      return PeoplePage(people: [self.owner], hasMore: true, page: 1, totalCount: 21, pageCount: 2)
    }))
    await store.refresh()
    let pager = PeoplePager(request: query(), store: store, defaults: defaults)
    await pager.loadPending()
    pager.go(to: 2)
    let load = Task { await pager.loadPending() }
    await fulfillment(of: [started], timeout: 3)
    load.cancel()
    lateReply?.resume(returning: PeoplePage(
      people: [], hasMore: false, page: 2, totalCount: 21, pageCount: 2))
    await load.value
    XCTAssertEqual(pager.page?.page, 1)
    XCTAssertEqual(PeoplePager(request: query(), store: store, defaults: defaults).pending, 1)
  }

  @MainActor
  func testSocialLayout() async throws {
    for asset in ["SocialVerified", "SocialProtected", "SocialBot"] {
      XCTAssertNotNil(UIImage(named: asset))
    }
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = AppStore(core: FixtureCore(owner: owner, fetch: { request in
      let rows = (0..<20).map { index -> NativePerson in
        let i = index % 4
        return NativePerson(
          id: String(index), name: ["林见山", "橘子汽水", "月相观测站", "远航的人在海边收集每一个晴天"][i],
          handle: ["jianfilm", "mikan_days", "moon_phase_daily", "seaside_postcards"][i],
          bio: ["街头摄影，记录城市和散步时的光。", nil, "发布月相、日出与日落时间。",
                "沿着海岸线旅行，收集照片、手绘地图和每一个晴天。这里写一些路上遇到的事情，也分享在海边的生活。"][i],
          isFollower: true, isFollowing: i == 0 || i == 3, isVerified: i == 0 || i == 3,
          isProtected: i == 1, isAutomated: i == 2, badge: i == 0 || i == 3 ? .mutual : .none)
      }
      if request.category == nil {
        let matches = rows.filter { $0.bio?.contains(request.text) == true }
        return PeoplePage(people: matches, hasMore: false, page: request.page)
      }
      return PeoplePage(people: rows, hasMore: true, page: request.page, totalCount: 234, pageCount: 12)
    }))
    await store.refresh()
    let pager = PeoplePager(request: query(), store: store, defaults: defaults)
    await pager.loadPending()
    pager.go(to: 5)
    await pager.loadPending()
    for size in [DynamicTypeSize.large, .accessibility1] {
      let screen = AppScreen(title: "Followers") {
        PeopleResults(request: self.query(), store: store, defaults: defaults)
      }
      .environment(\.dynamicTypeSize, size)
      .environment(\.colorScheme, size.isAccessibilitySize ? .dark : .light)
      try await capture(screen, name: "Social-\(size)")
    }
    var search = query(nil)
    search.text = "海边"
    let results = AppScreen(title: "Search") {
      PeopleResults(request: search, store: store, defaults: defaults)
    }
    try await capture(results, name: "Search-match")
  }
}

@available(iOS 26.0, *)
final class ProfileTests: XCTestCase {
  private let owner = NativePerson(
    id: "10", name: "Fixture", handle: "fixture", isFollower: false, isFollowing: false,
    isVerified: false, isProtected: false, isAutomated: false, badge: .none)
  private let day: Int64 = 86_400_000
  private let last: Int64 = 1_780_000_000_000
  private var profile: NativeProfile {
    let change = NativeChange(timestampMs: last, edits: [
      NativeEdit(field: "name", before: "小林", after: "林见山"),
      NativeEdit(field: "screen_name", before: "mtn_photo", after: "jianfilm"),
      NativeEdit(field: "bio", before: "📷 街头摄影，记录城市里的光。",
                 after: "📷 街头摄影，记录散步时的光。"),
      NativeEdit(field: "location", before: "", after: "海边"),
      NativeEdit(field: "is_verified", before: "false", after: "true"),
      NativeEdit(field: "banner", before: "", after: "https://pbs.twimg.com/profile_banners/20/123")
    ])
    let person = NativePerson(
      id: "20", name: "林见山", handle: "jianfilm", bio: "📷 街头摄影，记录散步时的光。\n和 @moon_phase 一起看月亮。 https://example.org",
      isFollower: true, isFollowing: true, isVerified: true, isProtected: false,
      isAutomated: false, badge: .mutual, change: change)
    return NativeProfile(
      person: person, location: "海边", link: "https://example.org", profession: "摄影师",
      joined: "Wed Oct 10 20:19:24 +0000 2018", birthday: "12-31", pinnedId: "1234567890",
      canDm: true, canMediaTag: false, formerHandles: ["mtn_photo", "citywalker"],
      jobs: [NativeJob(title: "摄影师", company: "海边工作室", start: "2024")],
      counts: ["following_count": 238, "followers_count": 10254, "statuses_count": 827,
               "media_count": 129, "favourites_count": 2314, "listed_count": 62],
      json: #"{"name":"林见山"}"#)
  }

  private var samples: [NativeSample] {
    [9800, 9900, 9878, 10135, 10100, 10151, 10254].enumerated().map { index, value in
      NativeSample(timestampMs: last - Int64(6 - index) * 7 * day, value: Int64(value))
    }
  }

  func testPagePreservesDistinctSnapshotsForTheSamePerson() throws {
    var earlier = profile
    earlier.timestampMs = last - day
    var later = profile
    later.timestampMs = last
    let person = profile.person
    let page = PeoplePage(people: [person, person], snapshots: [0: later, 1: earlier], hasMore: false, page: 2)
    let codec = CorePigeonCodec.shared
    let decoded = try XCTUnwrap(codec.decode(codec.encode(page)) as? PeoplePage)
    XCTAssertEqual(decoded.source(for: person, at: 0), .snapshot(later))
    XCTAssertEqual(decoded.source(for: person, at: 1), .snapshot(earlier))
    XCTAssertEqual(decoded.source(for: owner, at: 0), .person(owner))
    XCTAssertEqual(decoded.source(for: person, at: 2), .person(person))
  }

  func testLinksAndGraphemes() {
    XCTAssertNil(ProfileLinks.web("file:///private/file"))
    XCTAssertNil(ProfileLinks.web("https://user:pass@example.org"))
    XCTAssertNil(ProfileLinks.profile("abc/other"))
    XCTAssertNil(ProfileLinks.byID("23?redirect=x"))
    XCTAssertNotNil(ProfileLinks.profile("city_walker"))
    XCTAssertNil(ProfilePhoto(path: nil, url: "https://pbs.twimg.com.example.org/1", isAvatar: true).remote)
    let emoji = "👩🏽‍🚀"
    let delta = ProfileTextEdit("海边\(emoji)旧", "海边\(emoji)新")
    XCTAssertEqual(delta.before.characters.count, 4)
    XCTAssertEqual(String(delta.after.characters), "海边\(emoji)新")
    XCTAssertEqual(delta.before.runs.count, 2)
    XCTAssertEqual(delta.after.runs.count, 2)
    XCTAssertTrue(ProfileTextEdit("", "加入").before.characters.isEmpty)
  }

  func testPeriodsUseLatestReadingAndIncludeCutoff() {
    XCTAssertEqual(ProfileMetricChart.Period.week.points(in: samples).count, 2)
    XCTAssertEqual(ProfileMetricChart.Period.month.points(in: samples).count, 5)
    XCTAssertEqual(ProfileMetricChart.Period.all.points(in: samples).count, 7)
    XCTAssertTrue(ProfileMetricChart.Period.week.points(in: []).isEmpty)
  }

  @MainActor
  func testProfileOwnershipAndHistoryPage() async throws {
    let store = AppStore(core: FixtureCore(owner: owner, profileData: profile))
    await store.refresh()
    do {
      _ = try await store.profile(owner: "other", id: profile.person.id)
      XCTFail("Unexpected cross-account access")
    } catch {
      XCTAssertEqual(error.localizedDescription, String(localized: "Select an account and try again."))
    }
    let local = try await store.profile(owner: owner.id, id: "", handle: "jianfilm")
    XCTAssertEqual(local.person.id, profile.person.id)
    let pager = PageLoader(store: store, owner: owner.id) { page in
      try await store.history(owner: self.owner.id, id: self.profile.person.id, page: page)
    }
    await pager.loadPending()
    pager.go(to: 5)
    await pager.loadPending()
    XCTAssertEqual(pager.page?.profiles.first?.runId, "SAMPLE-5")
    pager.go(to: 6)
    XCTAssertNil(pager.pending)
  }

  @MainActor
  func testPhotoExportPreservesBytesAndLimitsFiles() throws {
    let fm = FileManager.default
    let root = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                          appropriateFor: nil, create: true)
    let folder = root.appendingPathComponent("media_history/\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: folder) }
    let source = folder.appendingPathComponent("account-name.jpg")
    let data = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).pngData { context in
      UIColor.red.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
    }
    try data.write(to: source)
    let photo = ProfilePhoto(path: source.path, url: nil, isAvatar: true)
    let copy = try photo.prepareExport()
    XCTAssertEqual(copy.file.url.lastPathComponent, "avatar.png")
    XCTAssertEqual(try Data(contentsOf: copy.file.url), data)
    copy.discard()
    XCTAssertFalse(fm.fileExists(atPath: copy.file.url.deletingLastPathComponent().path))
    XCTAssertEqual(try Data(contentsOf: source), data)
    let link = folder.appendingPathComponent("link")
    try fm.createSymbolicLink(at: link, withDestinationURL: source)
    XCTAssertThrowsError(try ProfilePhoto(path: link.path, url: nil, isAvatar: true).prepareExport())
    let outside = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: outside) }
    try data.write(to: outside)
    XCTAssertThrowsError(try ProfilePhoto(path: outside.path, url: nil, isAvatar: false).prepareExport())
    try Data("data".utf8).write(to: source)
    XCTAssertThrowsError(try photo.prepareExport())
  }

  @MainActor
  func testFormerUsernamesLayout() async throws {
    var sample = profile
    sample.person.bio = nil
    sample.jobs = []
    for count in [1, 3] {
      sample.formerHandles = Array(["yesterday_12", "sample", "archive"].prefix(count))
      let content = ProfileContent(profile: sample, isOwner: false, onMetric: { _ in }, onPhoto: { _ in },
                                   onHistory: nil, onFormerHandles: {}, visitActions: { _ in EmptyView() })
      try await capture(ScrollView { content }.environment(\.dynamicTypeSize, .accessibility1),
                        name: "Former-usernames-\(count)")
    }
  }

  @MainActor
  func testWorkExperienceLayout() async throws {
    var sample = profile
    sample.jobs = [
      NativeJob(title: "摄影师", company: "海边工作室", kind: "全职", start: "2024", end: "至今"),
      NativeJob(title: "图片编辑", company: "自然杂志", start: "2022", end: "2024")
    ]
    let change = NativeChange(timestampMs: last, edits: [
      NativeEdit(field: "professional_category", before: "编辑", after: "摄影师"),
      NativeEdit(field: "work_experiences", before: "图片编辑 · 自然杂志 (2022 - 2024)",
                 after: "摄影师 · 海边工作室 · 全职 (2024 - 至今)\n图片编辑 · 自然杂志 (2022 - 2024)")
    ])
    sample.person.change = change
    let store = AppStore(core: FixtureCore(owner: owner, profileData: sample))
    await store.refresh()
    let detail = NavigationStack { ProfileView(owner: owner.id, source: .person(sample.person)) }
    try await capture(detail.environmentObject(store), name: "Work-expanded")
    let comparison = AppScreen(title: "Compare Changes") {
      SocialList { ProfileChangeRow(person: sample.person, change: change) }
    }
    try await capture(comparison.environmentObject(store).environment(\.dynamicTypeSize, .xLarge),
                      name: "Work-comparison")
  }

  @MainActor
  func testProfileLayout() async throws {
    let store = AppStore(core: FixtureCore(owner: owner, profileData: profile, samples: samples))
    await store.refresh()
    let current = ProfileView(owner: owner.id, source: .person(profile.person))
    let detail = NavigationStack { current }.environmentObject(store)
    try await capture(detail, name: "Detail-live")
    var historic = profile
    historic.person.name = "曾用名和特别长的昵称一起换行时也要能看到认证标记"
    historic.timestampMs = last
    historic.runId = "SAMPLE-5"
    let snapshot = NavigationStack { ProfileView(owner: owner.id, source: .snapshot(historic)) }
      .environmentObject(store).environment(\.dynamicTypeSize, .accessibility1)
      .environment(\.colorScheme, .dark)
    try await capture(snapshot, name: "Detail-historical")
    let changes = NavigationStack { ProfileComparison(owner: owner.id, userID: profile.person.id) }
      .environmentObject(store)
    try await capture(changes, name: "Detail-comparison")
    let history = NavigationStack { ProfileHistory(owner: owner.id, userID: profile.person.id, store: store) }
      .environmentObject(store)
    try await capture(history, name: "Detail-history")
    let chart = ProfileMetricSheet(owner: owner.id, userID: profile.person.id, field: .followers)
      .environmentObject(store)
    try await capture(chart, name: "Detail-chart")
  }
}

@MainActor
private final class ScheduleStub: ScheduleWakeups, ScheduleNotifying {
  var enabled = false
  var allowed = false
  var permissionRequests = 0
  var notifications: [(Int64, String, String)] = []
  func authorize() async -> Bool {
    permissionRequests += 1
    return allowed
  }
  func post(attempt: Int64, title: String, body: String) async {
    notifications.append((attempt, title, body))
  }

  static let disabled = NativeSchedule(enabled: false, frequency: .daily, intervalMinutes: 360,
                                       hour: 8, minute: 30, weekdays: [1, 3, 5], dayOfMonth: 31)
  var value = disabled
  var requests: [String] = []
  var expired: [String] = []
  var pending: Date?
  var reject = false
  var denyGrace = false
  var grants: [ScheduleDelivery] = []
  var endedGrants = 0
  var run: () async throws -> NativeSchedule = { throw FixtureCore.Unexpected.command }

  func request(at date: Date) throws {
    if reject { throw FixtureCore.Unexpected.command }
    pending = date
  }

  func cancel() { pending = nil }

  func beginGracePeriod() -> ScheduleDelivery? {
    guard !denyGrace else { return nil }
    let grant = ScheduleDelivery { [weak self] _ in self?.endedGrants += 1 }
    grants.append(grant)
    return grant
  }
}

@available(iOS 26.0, *)
@MainActor
final class ScheduleTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)
  private let owner = NativePerson(
    id: "1", name: "Sample", handle: "sample", isFollower: false, isFollowing: false,
    isVerified: false, isProtected: false, isAutomated: false, badge: .none)

  func testBackgroundConfigurationAndDraftValidation() async throws {
    let bundle = Bundle.main
    let ids = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String])
    let modes = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String])
    XCTAssertTrue(modes.contains("processing"))
    XCTAssertTrue(ids.contains(try XCTUnwrap(bundle.bundleIdentifier) + ".scheduled-sync"))
    var plan = ScheduleStub.disabled
    plan.enabled = true
    plan.accountId = "missing"
    XCTAssertNotNil(plan.validationMessage(accounts: [owner], now: now))
    plan.accountId = owner.id
    plan.customDateMs = 1_800_000_060_000
    let codec = CorePigeonCodec.shared
    for frequency in ScheduleFrequency.allCases {
      plan.frequency = frequency
      XCTAssertNil(plan.validationMessage(accounts: [owner], now: now))
      XCTAssertEqual(codec.decode(codec.encode(plan)) as? NativeSchedule, plan)
    }
    plan.frequency = .weekly
    plan.weekdays = []
    XCTAssertNotNil(plan.validationMessage(accounts: [owner], now: now))
    plan.frequency = .customDate
    plan.customDateMs = 1_800_000_000_000
    XCTAssertNotNil(plan.validationMessage(accounts: [owner], now: now))
    plan.enabled = false
    XCTAssertNil(plan.validationMessage(accounts: [], now: now))
  }

  func testRegistrationFailureAndCancellation() async throws {
    let stub = ScheduleStub()
    let controller = ScheduleCoordinator(core: FixtureCore(schedule: stub), wakeups: stub, now: { self.now })
    await controller.coreReady()
    var draft = ScheduleStub.disabled
    draft.enabled = true
    draft.nextRunMs = 1_800_000_060_000
    stub.reject = true
    try await controller.save(draft)
    XCTAssertTrue(controller.unavailable)
    XCTAssertNil(stub.pending)
    stub.reject = false
    controller.setForeground(true)
    XCTAssertFalse(controller.unavailable)
    XCTAssertEqual(stub.pending, now.addingTimeInterval(60))
    try await controller.save(ScheduleStub.disabled)
    XCTAssertNil(stub.pending)
    XCTAssertTrue(stub.requests.isEmpty)
  }

  func testBackgroundResultIsOptInAndOnlyForANewAttempt() async throws {
    let stub = ScheduleStub()
    stub.value.enabled = true
    stub.value.nextRunMs = 1_799_999_999_000
    stub.value.accountId = "private-id"
    let controller = ScheduleCoordinator(core: FixtureCore(schedule: stub), wakeups: stub,
                                         notifications: stub, now: { self.now })
    controller.language = .simplifiedChinese
    await controller.coreReady()
    XCTAssertFalse(controller.notifyOnFinish)
    XCTAssertEqual(stub.permissionRequests, 0)
    let denied = await controller.requestNotifications()
    XCTAssertFalse(denied)
    stub.allowed = true
    let granted = await controller.requestNotifications()
    XCTAssertTrue(granted)
    XCTAssertFalse(controller.notifyOnFinish, "Changing a draft must not save it")
    try await controller.save(stub.value, notify: granted)
    XCTAssertTrue(controller.notifyOnFinish)
    var completed = stub.value
    completed.lastRunMs = 1_800_000_000_000
    completed.lastResult = "success"
    completed.nextRunMs = 1_800_086_400_000
    stub.run = {
      controller.claimed(completed)
      return completed
    }
    defer { stub.run = { throw FixtureCore.Unexpected.command } }
    controller.receive(ScheduleDelivery { XCTAssertTrue($0) })
    for _ in 0..<30 where controller.running { await Task.yield() }
    XCTAssertEqual(stub.notifications.map { $0.0 }, [1_800_000_000_000])
    XCTAssertEqual(stub.notifications.first?.1, "定时同步")
    XCTAssertEqual(stub.notifications.first?.2, "同步完成")
    stub.value.lastRunMs = completed.lastRunMs
    await controller.load()
    controller.receive(ScheduleDelivery { XCTAssertTrue($0) })
    for _ in 0..<30 where controller.running { await Task.yield() }
    XCTAssertEqual(stub.notifications.count, 1)
    XCTAssertEqual(stub.permissionRequests, 2)
    try await controller.save(completed, notify: false)
    XCTAssertFalse(controller.notifyOnFinish)
    completed.lastRunMs = 1_800_000_000_100
    await controller.load()
    controller.receive(ScheduleDelivery { XCTAssertTrue($0) })
    for _ in 0..<30 where controller.running { await Task.yield() }
    XCTAssertEqual(stub.notifications.count, 1)
  }

  func testColdWakeAndForegroundShareOneOccurrence() async throws {
    let stub = ScheduleStub()
    stub.value.enabled = true
    stub.value.nextRunMs = 1_799_999_999_000
    var completed = stub.value
    completed.nextRunMs = 1_800_086_400_000
    completed.lastResult = "success"
    stub.run = { completed }
    let controller = ScheduleCoordinator(core: FixtureCore(schedule: stub), wakeups: stub, now: { self.now })
    var answers: [Bool] = []
    let wake = ScheduleDelivery { answers.append($0) }
    controller.receive(wake)
    XCTAssertTrue(stub.requests.isEmpty)
    await controller.coreReady()
    controller.setForeground(true)
    for _ in 0..<30 where controller.running { await Task.yield() }
    wake.expire()
    XCTAssertEqual(answers, [true])
    XCTAssertEqual(stub.requests.count, 1)
    XCTAssertTrue(stub.expired.isEmpty)
    XCTAssertEqual(stub.pending, completed.nextDate)
    controller.setForeground(false)
  }

  func testForegroundCatchUpHandsOffToBackgroundWake() async throws {
    let stub = ScheduleStub()
    stub.value.enabled = true
    stub.value.nextRunMs = 1_799_999_999_000
    let controller = ScheduleCoordinator(core: FixtureCore(schedule: stub), wakeups: stub,
                                         notifications: stub, now: { self.now })
    var answers: [Bool] = []
    let wake = ScheduleDelivery { answers.append($0) }
    stub.run = {
      controller.setForeground(false)
      controller.setForeground(false)
      XCTAssertEqual(stub.grants.count, 1)
      XCTAssertEqual(stub.endedGrants, 0)
      controller.receive(wake)
      XCTAssertTrue(answers.isEmpty)
      XCTAssertEqual(stub.endedGrants, 1)
      stub.grants.first?.expire()
      controller.receive(ScheduleDelivery { XCTAssertTrue($0) })
      var completed = ScheduleStub.disabled
      completed.lastResult = "success"
      return completed
    }
    defer { stub.run = { throw FixtureCore.Unexpected.command } }
    await controller.coreReady()
    controller.setForeground(true)
    for _ in 0..<30 where controller.running { await Task.yield() }
    wake.expire()
    XCTAssertEqual(answers, [true])
    XCTAssertEqual(stub.requests.count, 1)
    XCTAssertEqual(stub.endedGrants, 1)
    XCTAssertTrue(stub.expired.isEmpty)
  }

  func testCatchUpReleasesGraceOnReturnAndCompletion() async {
    let stub = ScheduleStub()
    stub.value.enabled = true
    stub.value.nextRunMs = 1_799_999_999_000
    let controller = ScheduleCoordinator(core: FixtureCore(schedule: stub), wakeups: stub,
                                         notifications: stub, now: { self.now })
    stub.run = {
      controller.setForeground(false)
      controller.setForeground(true)
      XCTAssertEqual(stub.endedGrants, 1)
      controller.setForeground(false)
      stub.grants.first?.expire()
      return ScheduleStub.disabled
    }
    defer { stub.run = { throw FixtureCore.Unexpected.command } }
    await controller.coreReady()
    controller.setForeground(true)
    for _ in 0..<30 where controller.running { await Task.yield() }
    XCTAssertEqual(stub.requests.count, 1)
    XCTAssertEqual(stub.grants.count, 2)
    XCTAssertEqual(stub.endedGrants, 2)
    XCTAssertTrue(stub.expired.isEmpty)
  }

  func testCatchUpExpiresOnlyItsRequestWhenGraceEndsOrIsDenied() async {
    for denied in [false, true] {
      let stub = ScheduleStub()
      stub.denyGrace = denied
      stub.value.enabled = true
      stub.value.nextRunMs = 1_799_999_999_000
      let controller = ScheduleCoordinator(core: FixtureCore(schedule: stub), wakeups: stub,
                                           notifications: stub, now: { self.now })
      stub.run = {
        controller.claimed(ScheduleStub.disabled)
        controller.setForeground(false)
        stub.grants.first?.expire()
        stub.grants.first?.expire()
        controller.setForeground(false)
        return ScheduleStub.disabled
      }
      defer { stub.run = { throw FixtureCore.Unexpected.command } }
      await controller.coreReady()
      controller.setForeground(true)
      for _ in 0..<30 where controller.running || stub.expired.isEmpty { await Task.yield() }
      XCTAssertEqual(stub.requests.count, 1)
      XCTAssertEqual(stub.expired, stub.requests)
      XCTAssertEqual(stub.endedGrants, denied ? 0 : 1)
      XCTAssertNil(stub.pending)
    }
  }

  func testExpirationBeforeDispatchDoesNotStartSync() async {
    let stub = ScheduleStub()
    stub.value.enabled = true
    stub.value.nextRunMs = 1_799_999_999_000
    let controller = ScheduleCoordinator(core: FixtureCore(schedule: stub), wakeups: stub, now: { self.now })
    await controller.coreReady()
    var answers: [Bool] = []
    let wake = ScheduleDelivery { answers.append($0) }
    controller.receive(wake)
    wake.expire()
    for _ in 0..<30 where controller.running { await Task.yield() }
    XCTAssertEqual(answers, [false])
    XCTAssertTrue(stub.requests.isEmpty)
    XCTAssertTrue(stub.expired.isEmpty)
    XCTAssertEqual(stub.pending, now.addingTimeInterval(300))
  }

  func testBusyRetryIsArmedBeforeCompletion() async {
    let stub = ScheduleStub()
    stub.value.enabled = true
    stub.value.nextRunMs = 1_799_999_999_000
    let controller = ScheduleCoordinator(core: FixtureCore(schedule: stub), wakeups: stub, now: { self.now })
    await controller.coreReady()
    var retry: Date?
    controller.receive(ScheduleDelivery { success in
      XCTAssertFalse(success)
      retry = stub.pending
    })
    for _ in 0..<30 where controller.running { await Task.yield() }
    XCTAssertEqual(retry, now.addingTimeInterval(60))
    XCTAssertEqual(stub.requests.count, 1)
  }

  func testExpiredDeliveryTargetsOnlyItsRequest() async throws {
    let stub = ScheduleStub()
    stub.value.enabled = true
    stub.value.nextRunMs = 1_799_999_999_000
    var gate: CheckedContinuation<NativeSchedule, Never>?
    stub.run = { await withCheckedContinuation { gate = $0 } }
    let controller = ScheduleCoordinator(core: FixtureCore(schedule: stub), wakeups: stub, now: { self.now })
    await controller.coreReady()
    var answers: [Bool] = []
    let wake = ScheduleDelivery { answers.append($0) }
    controller.receive(wake)
    for _ in 0..<30 where gate == nil { await Task.yield() }
    XCTAssertEqual(stub.requests.count, 1)
    controller.claimed(ScheduleStub.disabled)
    wake.expire()
    wake.expire()
    for _ in 0..<30 where stub.expired.isEmpty { await Task.yield() }
    XCTAssertEqual(stub.expired, stub.requests)
    gate?.resume(returning: ScheduleStub.disabled)
    for _ in 0..<30 where controller.running { await Task.yield() }
    XCTAssertEqual(answers, [false])
    XCTAssertNil(stub.pending)
  }

  func testAcknowledgmentOnlyClearsThePresentedResult() async throws {
    var calls: [Int64] = []
    let result = NativeSession(status: .failed, stage: "failed", generation: 5)
    let store = AppStore(core: FixtureCore(owner: owner, onAcknowledge: { calls.append($0) }, session: result))
    let running = NativeSession(status: .running, stage: "preparing", generation: 5)
    store.sessionChanged(session: running)
    try await store.acknowledge(running)
    try await store.acknowledge(result)
    XCTAssertTrue(calls.isEmpty)
    XCTAssertTrue(store.isSyncing)
    await store.refresh()
    try await store.acknowledge(NativeSession(status: .failed, stage: "failed", generation: 4))
    XCTAssertTrue(calls.isEmpty)
    try await store.acknowledge(result)
    try await store.acknowledge(result)
    XCTAssertEqual(calls, [5])
    XCTAssertEqual(store.session.status, .idle)
    XCTAssertTrue(NativeSession(status: .stopped, stage: "").isResult)
    XCTAssertTrue(NativeSession(status: .completed, stage: "").isResult)
  }

  func testProgressCodecAndRateLimitLayout() async throws {
    let store = AppStore(core: FixtureCore(owner: owner))
    await store.refresh()
    var session = NativeSession(
      status: .running, stage: "fetchingNetwork", completed: 60, total: 146,
      resumeAt: Int64(Date().addingTimeInterval(185).timeIntervalSince1970 * 1000),
      step: "fetchingFollowers", currentBatch: 3, overall: 0.32,
      stages: ["preparing", "initializingServices", "fetchingNetwork", "analyzingChanges",
               "downloadingMedia", "savingResults", "finalizing"], completedStages: 2, generation: 6)
    let codec = CorePigeonCodec.shared
    XCTAssertEqual(codec.decode(codec.encode(session)) as? NativeSession, session)
    store.sessionChanged(session: session)
    let screen = SyncProgressView().environmentObject(store)
    try await capture(screen.environment(\.locale, Locale(identifier: "zh-Hans")), name: "Sync-wait")
    session.status = .paused
    session.resumeAt = nil
    session.currentBatch = nil
    session.stage = "downloadingMedia"
    session.step = "downloadingMedia"
    session.currentItemName = "sample.png"
    session.completedStages = 4
    session.overall = 0.81
    store.sessionChanged(session: session)
    try await capture(screen.environment(\.colorScheme, .dark).environment(\.dynamicTypeSize, .accessibility1),
                      name: "Sync-paused")
  }

  func testSyncLogUsesOnlyTheSelectedRun() async throws {
    let store = AppStore(core: FixtureCore(owner: owner))
    await store.refresh()
    store.sessionChanged(session: NativeSession(status: .running, stage: "preparing"))
    let delta = try await store.logs(since: 2, syncOwner: owner.id)
    XCTAssertEqual(delta.lines, ["Saved 20 profiles"])
    do {
      _ = try await store.logs(since: 0, syncOwner: "someone-else")
      XCTFail("Must not fall back to global logs")
    } catch {}
    try await capture(SyncProgressView().environmentObject(store), name: "Sync-progress")
    let screen = NavigationStack { LogViewer(syncOwner: owner.id) }.environmentObject(store)
    try await capture(screen, name: "Sync-log")
  }

  func testScheduleLayout() async throws {
    let stub = ScheduleStub()
    stub.value.enabled = true
    stub.value.frequency = .weekly
    stub.value.nextRunMs = 1_800_086_400_000
    stub.value.lastRunMs = 1_799_913_600_000
    stub.value.lastResult = "success"
    let store = AppStore(core: FixtureCore(owner: owner, schedule: stub), wakeups: stub)
    await store.refresh()
    for mode in [ScheduleFrequency.weekly, .interval, .customDate] {
      stub.value.frequency = mode
      stub.value.customDateMs = 1_900_000_000_000
      if mode == .customDate { stub.value.nextRunMs = stub.value.customDateMs }
      await store.schedule.coreReady()
      let screen = NavigationStack { SchedulePreferences(controller: store.schedule) }.environmentObject(store)
      try await capture(screen, name: "Schedule-\(mode)")
    }
  }
}
