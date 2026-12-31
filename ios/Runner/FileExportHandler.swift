import Flutter
import UIKit

/// iOS side of `com.nl8526.autonitor/backup_file`. Same method, arguments, results and
/// error codes as `MainActivity.kt`.
final class FileExportHandler: NSObject {
  private var pendingResult: FlutterResult?

  func attach(to messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.nl8526.autonitor/backup_file", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "savePreparedFile" else {
      result(FlutterMethodNotImplemented)
      return
    }
    guard pendingResult == nil else {
      result(
        FlutterError(
          code: "backup_in_progress", message: "Another backup save is already active.",
          details: nil))
      return
    }

    // `mimeType` is Android-only: iOS derives the type from the file name, and `fileName`
    // is already the last path component of the staged file.
    let arguments = call.arguments as? [String: Any]
    var isDirectory: ObjCBool = false
    guard let sourcePath = arguments?["sourcePath"] as? String, !sourcePath.isEmpty,
      let fileName = arguments?["fileName"] as? String, !fileName.isEmpty,
      FileManager.default.fileExists(atPath: sourcePath, isDirectory: &isDirectory),
      !isDirectory.boolValue
    else {
      result(
        FlutterError(
          code: "invalid_backup_file", message: "Prepared backup file is unavailable.",
          details: nil))
      return
    }
    guard let presenter = Self.topViewController() else {
      result(
        FlutterError(
          code: "document_picker_failed", message: "No active window to present from.",
          details: nil))
      return
    }

    // `asCopy: true` leaves the staged file alone; Dart deletes it afterwards.
    let picker = UIDocumentPickerViewController(
      forExporting: [URL(fileURLWithPath: sourcePath)], asCopy: true)
    picker.delegate = self
    pendingResult = result
    presenter.present(picker, animated: true) { [weak self] in
      // Covers a swipe that UIKit does not report as a picker cancellation.
      picker.presentationController?.delegate = self
    }
  }

  /// Safe to call more than once; only the first call answers Dart.
  private func finish(_ value: Any?) {
    let result = pendingResult
    pendingResult = nil
    result?(value)
  }

  private static func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let scene =
      scenes.first { $0.activationState == .foregroundActive }
      ?? scenes.first { $0.activationState == .foregroundInactive }
    guard let windows = scene?.windows else { return nil }
    var top = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController
    while let presented = top?.presentedViewController, !presented.isBeingDismissed {
      top = presented
    }
    return top
  }
}

extension FileExportHandler: UIDocumentPickerDelegate {
  func documentPicker(
    _ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]
  ) {
    finish(urls.first?.absoluteString)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finish(nil)
  }
}

extension FileExportHandler: UIAdaptivePresentationControllerDelegate {
  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    finish(nil)
  }
}
