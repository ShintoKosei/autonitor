import Foundation
import Combine

/// A bounded bookmark per account/list. History never overwrites the live
/// position, and a new change report starts at the first page.
@available(iOS 26.0, *)
struct PageBookmark {
  static func clear(owner: String, defaults: UserDefaults) {
    for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("people.page.\(owner).") {
      defaults.removeObject(forKey: key)
    }
  }

  let defaults: UserDefaults
  let key: String
  let version: String

  init?(_ request: PeopleRequest, snapshot: CoreSnapshot?, defaults: UserDefaults) {
    guard let category = request.category else { return nil }
    let history = snapshot?.viewingRun
    let scope = request.comparison != nil ? "compare" : (history == nil ? "live" : "history")
    self.defaults = defaults
    key = "people.page.\(request.ownerId).\(category).\(scope)"
    let isTotal = Report.totals.contains { $0.key == category }
    if let comparison = request.comparison {
      version = "\(comparison.fromId):\(comparison.toId)"
    } else {
      version = history ?? (isTotal ? "" : snapshot?.lastUpdate ?? "")
    }
  }

  var page: Int64 {
    guard let saved = defaults.dictionary(forKey: key),
          saved["version"] as? String == version,
          let page = saved["page"] as? NSNumber else { return 1 }
    return max(1, page.int64Value)
  }

  func save(_ page: Int64) {
    defaults.set(["version": version, "page": page], forKey: key)
  }
}

protocol PageResult {
  var page: Int64 { get }
  func canLoad(_ target: Int64) -> Bool
}

extension PeoplePage: PageResult {
  @available(iOS 26.0, *)
  func source(for person: NativePerson, at index: Int) -> ProfileView.Source {
    if let snapshot = snapshots?[Int64(index)], snapshot.person.id == person.id {
      return .snapshot(snapshot)
    }
    return .person(person)
  }

  func canLoad(_ target: Int64) -> Bool {
    if let pageCount { return target <= pageCount }
    return hasMore && target == page + 1
  }
}

extension NativeProfilePage: PageResult {
  func canLoad(_ target: Int64) -> Bool { target <= pageCount }
}

/// A request belongs to one account and one revision. Keep showing the
/// last good page during a page turn and until a retry succeeds.
@available(iOS 26.0, *)
@MainActor
class PageLoader<Result: PageResult>: ObservableObject {
  private let store: AppStore
  private let revision: Int
  private let owner: String
  private let load: (Int64) async throws -> Result
  private var failedPage: Int64?

  @Published private(set) var page: Result?
  @Published private(set) var pending: Int64?
  @Published private(set) var failure: String?

  init(store: AppStore, owner: String, first: Int64 = 1, load: @escaping (Int64) async throws -> Result) {
    self.store = store
    self.owner = owner
    revision = store.revision
    pending = first
    self.load = load
  }

  func go(to target: Int64) {
    guard pending == nil, let page, target != page.page, target >= 1, page.canLoad(target) else { return }
    failure = nil
    pending = target
  }

  func retry() {
    guard pending == nil, let failedPage else { return }
    failure = nil
    pending = failedPage
  }

  private func current(_ target: Int64) -> Bool {
    !Task.isCancelled && pending == target && store.revision == revision
      && store.active?.id == owner
  }

  func loadPending() async {
    guard let target = pending else { return }
    guard current(target) else { return }
    do {
      let result = try await load(target)
      guard current(target) else { return }
      didLoad(result)
      page = result
      failedPage = nil
    } catch {
      guard current(target) else { return }
      failedPage = target
      failure = error.localizedDescription
    }
    pending = nil
  }

  func didLoad(_ result: Result) {}
}

@available(iOS 26.0, *)
@MainActor
final class PeoplePager: PageLoader<PeoplePage> {
  private let bookmark: PageBookmark?
  private var seen = Set<String>()
  private(set) var people: [NativePerson] = []

  init(request: PeopleRequest, store: AppStore, defaults: UserDefaults = .standard) {
    let saved = PageBookmark(request, snapshot: store.snapshot, defaults: defaults)
    bookmark = saved
    super.init(store: store, owner: request.ownerId, first: saved?.page ?? 1) { target in
      if target == 1 && !request.text.isEmpty {
        try await Task.sleep(for: .milliseconds(300))
      }
      var query = request
      query.page = target
      return try await store.people(query)
    }
  }

  override func didLoad(_ result: PeoplePage) {
    if let bookmark {
      people = result.people
      bookmark.save(result.page)
    } else {
      people.append(contentsOf: result.people.filter { seen.insert($0.id).inserted })
    }
  }
}
