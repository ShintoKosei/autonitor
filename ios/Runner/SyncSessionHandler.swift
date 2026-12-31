import Flutter
import UIKit

/// iOS side of `app.autonitor/ios_sync_session`. All calls arrive on the main thread.
final class SyncSessionHandler: NSObject {
  static let shared = SyncSessionHandler()

  private var isSyncing = false
  private var graceTask = UIBackgroundTaskIdentifier.invalid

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
    endSession()
    let channel = FlutterMethodChannel(
      name: "app.autonitor/ios_sync_session", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let arguments = call.arguments as? [String: Any]
    switch call.method {
    case "begin":
      isSyncing = true
      UIApplication.shared.isIdleTimerDisabled = true
      result(nil)
    case "setKeepAwake":
      let enabled = arguments?["enabled"] as? Bool ?? false
      UIApplication.shared.isIdleTimerDisabled = isSyncing && enabled
      result(nil)
    case "end":
      endSession()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func endSession() {
    isSyncing = false
    UIApplication.shared.isIdleTimerDisabled = false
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
}
