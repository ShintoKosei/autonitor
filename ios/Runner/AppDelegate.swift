import Flutter
import UIKit
import UserNotifications
import flutter_foreground_task

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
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

    // FlutterAppDelegate already implements UNUserNotificationCenterDelegate and forwards
    // to plugins; it only has to be installed.
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    fileExportHandler.attach(to: messenger)
    SyncSessionHandler.shared.attach(to: messenger)
  }
}
