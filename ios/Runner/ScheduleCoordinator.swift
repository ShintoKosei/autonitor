import BackgroundTasks
import Combine
import UIKit
import UserNotifications

/// Permission and delivery belong to this device, not to a portable schedule.
/// Background launches must never ask the user for permission.
@MainActor
protocol ScheduleNotifying: AnyObject {
  var enabled: Bool { get set }
  func authorize() async -> Bool
  func post(attempt: Int64, title: String, body: String) async
}

@MainActor
final class SystemScheduleNotifications: ScheduleNotifying {
  private let key = "autonitor.scheduledSync.notifications"
  var enabled: Bool {
    get { UserDefaults.standard.bool(forKey: key) }
    set { UserDefaults.standard.set(newValue, forKey: key) }
  }

  func authorize() async -> Bool {
    (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true
  }

  func post(attempt: Int64, title: String, body: String) async {
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    content.sound = .default
    let request = UNNotificationRequest(identifier: "scheduled-sync-\(attempt)", content: content, trigger: nil)
    // A notification failure must not change the stored result or retry a sync.
    try? await UNUserNotificationCenter.current().add(request)
  }
}

/// Only this adapter talks to BGTaskScheduler. Keep the scheduled request
/// separate from the Live Activity used for a user-initiated sync.
@MainActor
protocol ScheduleWakeups {
  func request(at date: Date) throws
  func cancel()
  func beginGracePeriod() -> ScheduleDelivery?
}

@MainActor
struct SystemScheduleWakeups: ScheduleWakeups {
  private static let identifier = (Bundle.main.object(
    forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String])?
    .first { $0.hasSuffix(".scheduled-sync") }

  private static var registered = false

  static func register(_ launch: @escaping @MainActor (ScheduleDelivery) -> Void) {
    guard !registered, let identifier else { return }
    registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
      MainActor.assumeIsolated {
        guard let task = task as? BGProcessingTask else {
          task.setTaskCompleted(success: false)
          return
        }
        let delivery = ScheduleDelivery { success in
          task.expirationHandler = nil
          task.setTaskCompleted(success: success)
        }
        task.expirationHandler = { [weak delivery] in
          DispatchQueue.main.async { delivery?.expire() }
        }
        launch(delivery)
      }
    }
  }

  func request(at date: Date) throws {
    guard Self.registered, let identifier = Self.identifier,
          UIApplication.shared.backgroundRefreshStatus == .available else { throw Failure.unavailable }
    let request = BGProcessingTaskRequest(identifier: identifier)
    request.earliestBeginDate = date
    request.requiresNetworkConnectivity = true
    try BGTaskScheduler.shared.submit(request)
  }

  func cancel() {
    if let id = Self.identifier { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: id) }
  }

  func beginGracePeriod() -> ScheduleDelivery? {
    var id = UIBackgroundTaskIdentifier.invalid
    let grace = ScheduleDelivery { _ in UIApplication.shared.endBackgroundTask(id) }
    id = UIApplication.shared.beginBackgroundTask(withName: "autonitor.scheduled-sync") { [weak grace] in
      grace?.expire()
    }
    return id == .invalid ? nil : grace
  }

  private enum Failure: Error { case unavailable }
}

/// A delivery can expire before Dart is ready, during the sync or after it
/// has finished. The completion must run exactly once in all three cases.
@MainActor
final class ScheduleDelivery {
  var onExpire: (() -> Void)?
  private var completion: ((Bool) -> Void)?

  init(completion: @escaping (Bool) -> Void) { self.completion = completion }

  func expire() {
    onExpire?()
    finish(false)
  }

  func finish(_ success: Bool) {
    let callback = completion
    completion = nil
    onExpire = nil
    callback?(success)
  }
}

extension NativeSchedule {
  var nextDate: Date? { enabled ? nextRunMs.map(Self.date) : nil }

  static func date(_ ms: Int64) -> Date {
    Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
  }
}

/// iOS supplies execution opportunities. Dart alone owns recurrence, due
/// checks, account validation and serialization with manual sync and restore.
@MainActor
final class ScheduleCoordinator: ObservableObject {
  @Published private(set) var current: NativeSchedule?
  @Published private(set) var unavailable = false
  @Published private(set) var loadFailed = false
  @Published private(set) var running = false
  @Published private(set) var saving = false

  private let core: NativeCoreProtocol
  private let wakeups: ScheduleWakeups
  private let notifications: ScheduleNotifying
  var language: AppLanguage = .system
  var notifyOnFinish: Bool { notifications.enabled }
  private let now: () -> Date
  private var foreground = false
  private var ready = false
  private var loading = false
  private var timer: Timer?
  private var delivery: ScheduleDelivery?
  private var grace: ScheduleDelivery?
  private var requestID: String?
  private var retryAfter: Date?

  init(core: NativeCoreProtocol, wakeups: ScheduleWakeups,
       notifications: ScheduleNotifying? = nil, now: @escaping () -> Date = Date.init) {
    self.core = core
    self.notifications = notifications ?? SystemScheduleNotifications()
    self.wakeups = wakeups
    self.now = now
  }

  func coreReady() async {
    ready = true
    await load()
  }

  func load() async {
    guard ready, !loading, !running, !saving else { return }
    loading = true
    loadFailed = false
    do {
      current = try await core.loadSchedule()
      loading = false
      reconcile()
    } catch {
      loading = false
      loadFailed = true
      if delivery != nil {
        retryBackground()
        finishDelivery(false)
      }
    }
  }

  func requestNotifications() async -> Bool {
    await notifications.authorize()
  }

  func save(_ draft: NativeSchedule, notify: Bool? = nil) async throws {
    guard !loading, !saving, !running else { throw Failure.busy }
    saving = true
    defer {
      saving = false
      reconcile()
    }
    // Changing delivery preferences alone must not recalculate an interval.
    if current != draft {
      current = try await core.saveSchedule(schedule: draft)
      retryAfter = nil
      loadFailed = false
    }
    if let notify { notifications.enabled = notify }
  }

  func setForeground(_ active: Bool) {
    foreground = active
    if active {
      endGracePeriod()
    } else if requestID != nil, delivery == nil, grace == nil {
      // Catch-up may start without a BGProcessingTask. Bridge the transition
      // to background without starting another sync or a Live Activity.
      grace = wakeups.beginGracePeriod()
      if let grace {
        grace.onExpire = { [weak self] in
          self?.grace = nil
          self?.expireRequest()
        }
      } else {
        expireRequest()
      }
    }
    if active, loadFailed {
      Task { await load() }
    } else {
      reconcile()
    }
  }

  func receive(_ wake: ScheduleDelivery) {
    guard delivery == nil else {
      wake.finish(true)
      return
    }
    delivery = wake
    endGracePeriod()
    wake.onExpire = { [weak self, weak wake] in
      guard let self, let wake, self.delivery === wake else { return }
      self.delivery = nil
      if !self.foreground { self.expireRequest() }
    }
    if loadFailed { Task { await load() } }
    else { reconcile() }
  }

  private func endGracePeriod() {
    grace?.finish(true)
    grace = nil
  }

  private func expireRequest() {
    if let id = requestID {
      requestID = nil
      Task { try? await core.expireScheduledSync(requestId: id) }
    }
    if current == nil || isDue { retryBackground() }
  }

  /// Sent as soon as the occurrence has been claimed, before network I/O.
  func claimed(_ schedule: NativeSchedule) {
    guard running else { return }
    current = schedule
    armBackground(schedule.nextDate)
  }

  private var isDue: Bool {
    guard let date = current?.nextDate else { return false }
    return date <= now()
  }

  private func reconcile() {
    timer?.invalidate()
    timer = nil
    guard ready, !loading, !saving, !running, let current else { return }
    guard let date = current.nextDate else {
      armBackground(nil)
      finishDelivery(true)
      return
    }

    let trigger = max(date, retryAfter ?? .distantPast)
    if trigger <= now(), foreground || delivery != nil {
      running = true
      retryAfter = nil
      Task { await run() }
      return
    }

    armBackground(trigger)
    finishDelivery(true)
    if foreground {
      let alarm = Timer(timeInterval: max(0.1, trigger.timeIntervalSince(now())), repeats: false) { [weak self] _ in
        Task { @MainActor in self?.reconcile() }
      }
      timer = alarm
      RunLoop.main.add(alarm, forMode: .common)
    }
  }

  private func run() async {
    // The delivery can expire between enqueueing this task and sending
    // anything to Dart. Do not start background work after that point.
    guard foreground || delivery != nil else {
      running = false
      if isDue { retryBackground() }
      return
    }
    let id = UUID().uuidString
    requestID = id
    let previousAttempt = current?.lastRunMs
    let success: Bool
    do {
      let result = try await core.runScheduledSync(requestId: id)
      current = result
      if isDue { retryAfter = now().addingTimeInterval(60) }
      success = result.lastResult == "success"
      // Dart also returns a schedule on an early or duplicate wake. Only a
      // new, persisted attempt may produce a notification. In the foreground
      // the result is already visible in the app.
      if !foreground, delivery != nil || grace != nil, notifications.enabled,
         let stamp = result.lastRunMs, stamp != previousAttempt, result.lastResult != nil {
        await notifications.post(attempt: stamp, title: language.localized("Scheduled Sync"),
                                 body: language.localized(result.resultMessage))
      }
    } catch {
      // A manual sync or database change can win the core write lock.
      // Retry the same occurrence without editing its saved date.
      retryAfter = now().addingTimeInterval(60)
      success = false
    }
    let wake = delivery
    delivery = nil
    requestID = nil
    running = false
    // Submit the next opportunity before iOS is free to suspend us.
    reconcile()
    endGracePeriod()
    wake?.finish(success)
  }

  private func finishDelivery(_ success: Bool) {
    let wake = delivery
    delivery = nil
    wake?.finish(success)
  }

  private func retryBackground() {
    armBackground(now().addingTimeInterval(5 * 60))
  }

  private func armBackground(_ date: Date?) {
    guard let date else {
      wakeups.cancel()
      unavailable = false
      return
    }
    do {
      try wakeups.request(at: date)
      unavailable = false
    } catch {
      // The foreground timer remains useful when iOS declines the request.
      unavailable = true
    }
  }

  private enum Failure: Error { case busy }
}
