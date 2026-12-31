import SwiftUI
import UniformTypeIdentifiers

/// Keep large ZIPs on disk. The Dart service keeps ownership until the
/// system document picker has finished copying or the user cancels.
struct PreparedExport: Identifiable {
  let url: URL
  var id: URL { url }
}

struct SettingsFileExporter: UIViewControllerRepresentable {
  let file: PreparedExport
  let finish: (Bool) -> Void

  func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }
  func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
    let picker = UIDocumentPickerViewController(forExporting: [file.url], asCopy: true)
    picker.delegate = context.coordinator
    return picker
  }

  func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

  final class Coordinator: NSObject, UIDocumentPickerDelegate {
    let finish: (Bool) -> Void
    init(finish: @escaping (Bool) -> Void) { self.finish = finish }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
      finish(!urls.isEmpty)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(false) }
  }
}

/// Only a coordinated, local, single-file copy crosses the bridge. Both
/// success and failure remove the private staging directory.
struct SettingsImport {
  let url: URL
  private let directory: URL

  static func stage(_ selected: URL, extension suffix: String) throws -> SettingsImport {
    let access = selected.startAccessingSecurityScopedResource()
    defer { if access { selected.stopAccessingSecurityScopedResource() } }
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("autonitor_import_\(UUID().uuidString)",
                                                          isDirectory: true)
    try fm.createDirectory(at: dir, withIntermediateDirectories: false)
    let local = dir.appendingPathComponent("source").appendingPathExtension(suffix)
    do {
      var coordinationError: NSError?
      var copyError: Error?
      NSFileCoordinator().coordinate(readingItemAt: selected, options: .withoutChanges,
                                     error: &coordinationError) { source in
        do {
          let info = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
          guard info.isRegularFile == true, info.isSymbolicLink != true else {
            throw CocoaError(.fileReadUnsupportedScheme)
          }
          try fm.copyItem(at: source, to: local)
        } catch { copyError = error }
      }
      if let error = coordinationError ?? copyError { throw error }
      return SettingsImport(url: local, directory: dir)
    } catch {
      try? fm.removeItem(at: dir)
      throw error
    }
  }

  func discard() { try? FileManager.default.removeItem(at: directory) }
}
