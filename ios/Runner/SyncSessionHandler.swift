import BackgroundTasks
import Flutter
import UIKit

/// iOS side of `com.nl8526.autonitor/ios_sync_session`. All calls arrive on the main thread.
final class SyncSessionHandler: NSObject {
  static let shared = SyncSessionHandler()

  private static let progressUnits: Int64 = 10_000

  private var channel: FlutterMethodChannel?
  private var isSyncing = false
  private var graceTask = UIBackgroundTaskIdentifier.invalid

  /// iOS 26+: the running BGContinuedProcessingTask. Typed as its superclass because a
  /// stored property cannot be limited to a newer iOS version.
  private var continuedTask: BGTask?
  private var continuedTaskRegistered = false
  private var latestFraction = 0.0
  private var latestTitle = ""
  private var latestSubtitle = ""

  /// Read from Info.plist rather than built from the bundle ID: re-signing tools change the
  /// bundle ID but may leave this list alone, and only listed identifiers can be registered.
  private static let continuedTaskIdentifier: String? = {
    let permitted =
      Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers")
      as? [String]
    return permitted?.first { $0.hasSuffix(".sync") }
  }()

  private override init() {
    super.init()
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(didEnterBackground),
      name: UIApplication.didEnterBackgroundNotification, object: nil)
    center.addObserver(
      self, selector: #selector(willEnterForeground),
      name: UIApplication.willEnterForegroundNotification, object: nil)
  }

  func attach(to messenger: FlutterBinaryMessenger) {
    // A new engine (for example after a hot restart) has no running sync.
    endSession(success: false)
    let channel = FlutterMethodChannel(
      name: "com.nl8526.autonitor/ios_sync_session", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    self.channel = channel
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let arguments = call.arguments as? [String: Any]
    switch call.method {
    case "begin":
      isSyncing = true
      latestFraction = 0
      latestTitle = arguments?["title"] as? String ?? ""
      latestSubtitle = arguments?["subtitle"] as? String ?? ""
      UIApplication.shared.isIdleTimerDisabled = true
      submitContinuedTask()
      result(nil)
    case "setKeepAwake":
      let enabled = arguments?["enabled"] as? Bool ?? false
      UIApplication.shared.isIdleTimerDisabled = isSyncing && enabled
      result(nil)
    case "updateProgress":
      latestFraction = arguments?["fraction"] as? Double ?? latestFraction
      latestSubtitle = arguments?["subtitle"] as? String ?? latestSubtitle
      reportProgress()
      result(nil)
    case "end":
      endSession(success: arguments?["success"] as? Bool ?? false)
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func endSession(success: Bool) {
    isSyncing = false
    UIApplication.shared.isIdleTimerDisabled = false
    finishContinuedTask(success: success)
    endGracePeriod()
  }

  // MARK: - Grace period

  @objc private func didEnterBackground() {
    if isSyncing { beginGracePeriod() }
  }

  @objc private func willEnterForeground() {
    endGracePeriod()
  }

  /// Lets requests already in flight finish (about 30 seconds). Dart starts no new ones
  /// once its suspend gate is closed.
  private func beginGracePeriod() {
    guard graceTask == .invalid else { return }
    graceTask = UIApplication.shared.beginBackgroundTask(withName: "autonitor.sync") {
      [weak self] in
      // The system kills the app if this task is still open when time runs out.
      self?.endGracePeriod()
    }
  }

  private func endGracePeriod() {
    guard graceTask != .invalid else { return }
    let task = graceTask
    graceTask = .invalid
    UIApplication.shared.endBackgroundTask(task)
  }

  // MARK: - Continued processing (iOS 26+)
  //
  // Best effort. The sync always runs in Dart; the task only keeps the process alive and
  // shows progress. Whatever fails here, the suspend gate in Dart takes over.
  // `compiler(>=6.2)` is Xcode 26, the first SDK that has these types.

  /// Must be called before `didFinishLaunching` returns, and only once per process.
  func registerContinuedTask() {
    #if compiler(>=6.2)
      guard #available(iOS 26.0, *), !continuedTaskRegistered,
        let identifier = Self.continuedTaskIdentifier
      else { return }
      continuedTaskRegistered = BGTaskScheduler.shared.register(
        forTaskWithIdentifier: identifier, using: .main
      ) { [weak self] task in
        guard let self, let task = task as? BGContinuedProcessingTask else {
          task.setTaskCompleted(success: false)
          return
        }
        self.startContinuedTask(task)
      }
    #endif
  }

  private func submitContinuedTask() {
    #if compiler(>=6.2)
      guard #available(iOS 26.0, *), continuedTaskRegistered, continuedTask == nil,
        let identifier = Self.continuedTaskIdentifier
      else { return }
      let request = BGContinuedProcessingTaskRequest(
        identifier: identifier, title: latestTitle, subtitle: latestSubtitle)
      // Run now or not at all; a queued task would start at a random later time.
      request.strategy = .fail
      do {
        try BGTaskScheduler.shared.submit(request)
      } catch {
        NSLog("Autonitor: continued processing unavailable: \(error)")
      }
    #endif
  }

  #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private func startContinuedTask(_ task: BGContinuedProcessingTask) {
      guard isSyncing, continuedTask == nil else {
        task.setTaskCompleted(success: true)  // The sync finished before the launch.
        return
      }
      continuedTask = task
      task.progress.totalUnitCount = Self.progressUnits
      task.expirationHandler = { [weak self, weak task] in
        // The calling thread is not documented.
        DispatchQueue.main.async {
          guard let self, let task, self.continuedTask === task else { return }
          self.expireContinuedTask()
        }
      }
      reportProgress()
      channel?.invokeMethod("continuedTaskStarted", arguments: nil)
    }
  #endif

  /// The system ended the task, or the user cancelled it in the Live Activity; iOS does not
  /// say which. Dart pauses the sync instead of failing it.
  private func expireContinuedTask() {
    if UIApplication.shared.applicationState == .background { beginGracePeriod() }
    channel?.invokeMethod("continuedTaskExpired", arguments: nil)
    finishContinuedTask(success: false)
  }

  private func finishContinuedTask(success: Bool) {
    #if compiler(>=6.2)
      if #available(iOS 26.0, *) {
        if let task = continuedTask as? BGContinuedProcessingTask {
          if success { task.progress.completedUnitCount = Self.progressUnits }
          task.setTaskCompleted(success: success)
        } else if continuedTaskRegistered, let identifier = Self.continuedTaskIdentifier {
          BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        }
      }
    #endif
    continuedTask = nil
  }

  private func reportProgress() {
    #if compiler(>=6.2)
      guard #available(iOS 26.0, *), let task = continuedTask as? BGContinuedProcessingTask
      else { return }
      // Stay below 100% until the sync has really ended.
      let units = Int64(latestFraction * Double(Self.progressUnits))
      task.progress.completedUnitCount = min(max(units, 0), Self.progressUnits - 1)
      if task.subtitle != latestSubtitle || task.title != latestTitle {
        task.updateTitle(latestTitle, subtitle: latestSubtitle)
      }
    #endif
  }
}
