import Flutter
import UIKit
import SwiftUI
import UserNotifications
import flutter_foreground_task

@main
@objc class AppDelegate: FlutterAppDelegate {
  private let fileExportHandler = FileExportHandler()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // BGTaskScheduler handlers must be registered before this method returns, but with
    // UIScene Flutter only creates the engine and its plugins afterwards. The plugin would
    // then register its (unused) refresh handler too late, which BackgroundTasks treats as fatal.
    SwiftFlutterForegroundTaskPlugin.registerAppRefreshForBackgroundLaunch()
    SyncSessionHandler.shared.registerContinuedTask()
    if #available(iOS 26.0, *) {
      SystemScheduleWakeups.register { [weak self] delivery in
        guard let store = self?.nativeStore() else {
          delivery.finish(false)
          return
        }
        store.schedule.receive(delivery)
      }
    }

    // FlutterAppDelegate already implements UNUserNotificationCenterDelegate and forwards
    // to plugins; it only has to be installed.
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // Single-scene app. Keep the one engine (and its Dart provider container)
  // alive across scene reconnection, including an in-progress sync.
  private let engine = FlutterEngine(name: "autonitor")
  private var nativeEvents: CoreEvents?

  // A processing task can cold-start the app without creating a scene.
  // Both launch paths must share the engine, providers and write lock.
  @available(iOS 26.0, *)
  private func nativeStore() -> AppStore? {
    if let existing = nativeEvents as? AppStore { return existing }
    guard startEngine(entrypoint: "nativeMain") else { return nil }
    let store = AppStore(core: NativeCore(binaryMessenger: engine.binaryMessenger))
    nativeEvents = store
    CoreEventsSetup.setUp(binaryMessenger: engine.binaryMessenger, api: store)
    return store
  }

  private(set) lazy var rootController: UIViewController = {
    if #available(iOS 26.0, *) {
      guard let store = nativeStore() else {
        return UIHostingController(rootView: CoreUnavailableView())
      }
      return UIHostingController(rootView: NativeTabs().environmentObject(store))
    }

    startEngine(entrypoint: "main")
    return FlutterViewController(engine: engine, nibName: nil, bundle: nil)
  }()

  @discardableResult
  private func startEngine(entrypoint: String) -> Bool {
    guard engine.run(withEntrypoint: entrypoint) else { return false }
    GeneratedPluginRegistrant.register(with: engine)
    fileExportHandler.attach(to: engine.binaryMessenger)
    SyncSessionHandler.shared.attach(to: engine.binaryMessenger)
    return true
  }

  // Without a FlutterViewController there is no view to send lifecycle events
  // to the Dart sync service. Do not duplicate them in the legacy Flutter app.
  func notifyCore(_ state: String) {
    if #available(iOS 26.0, *), engine.viewController == nil {
      engine.lifecycleChannel.sendMessage("AppLifecycleState.\(state)")
      (nativeEvents as? AppStore)?.schedule.setForeground(state == "resumed")
    }
  }
}
