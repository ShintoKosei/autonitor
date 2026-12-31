import SwiftUI
import UniformTypeIdentifiers

extension ArchiveKind {
  var title: LocalizedStringKey {
    switch self {
    case .config: "Settings"
    case .database: "Database"
    case .media: "Saved Media"
    case .all: "All Data"
    }
  }

  var symbol: String {
    switch self {
    case .config: "gear"
    case .database: "cylinder"
    case .media: "photo.on.rectangle"
    case .all: "archivebox"
    }
  }

  var suffix: String {
    switch self {
    case .config: "json"
    case .database: "db"
    case .media, .all: "zip"
    }
  }

  var contentType: UTType {
    switch self {
    case .config: .json
    // A .db file has no consistent registered type across file providers.
    case .database: .data
    case .media, .all: .zip
    }
  }

  var warning: LocalizedStringKey {
    switch self {
    case .config: "This replaces your current settings, including the network configuration."
    case .database: "This replaces all local accounts, relationships and sync history."
    case .media: "This replaces all locally saved avatars and banners."
    case .all: "This replaces settings, local accounts, sync history and saved media."
    }
  }
}

private extension NativeTransfer {
  var label: LocalizedStringKey {
    switch stage {
    case "backup": "Creating Backup…"
    case "extracting": "Extracting Files…"
    case "validatingDatabase": "Checking Database…"
    case "importingDatabase": "Restoring Database…"
    case "replacingMedia": "Restoring Media…"
    default: "Preparing Restore…"
    }
  }
}

@available(iOS 26.0, *)
struct BackupPreferences: View {
  @EnvironmentObject private var store: AppStore
  @State private var kind: ArchiveKind = .all
  @State private var importing = false
  @State private var selected: URL?
  @State private var file: PreparedExport?
  @State private var working = false
  @State private var cancelling = false
  @State private var failure: String?
  @State private var notice: LocalizedStringKey?
  @State private var exported = false

  var body: some View {
    AppForm {
      if working {
        progress
      } else {
        Section {
          actions(restore: false)
        } header: {
          Text("Back Up")
        } footer: {
          Text("Save a copy in Files. Login cookies and remote API keys are excluded.")
        }
        Section {
          actions(restore: true)
        } header: {
          Text("Restore")
        } footer: {
          Text("Only restore files you trust. Restored accounts may need to sign in again.")
        }
        if store.isSyncing { Text("Wait for the current sync to finish.") }
      }
    }
    .appPage(Text("Backup & Restore"))
    .toolbar(.hidden, for: .tabBar)
    .navigationBarBackButtonHidden(working)
    .sheet(item: $file, onDismiss: {
      Task {
        await store.releaseArchive()
        if exported { notice = "Backup Saved" }
        exported = false
      }
    }) { export in
      SettingsFileExporter(file: export) { saved in
        exported = saved
        file = nil
      }
    }
    .fileImporter(isPresented: $importing, allowedContentTypes: [kind.contentType]) { result in
      switch result {
      case .success(let url): selected = url
      case .failure(let error):
        if (error as? CocoaError)?.code != .userCancelled {
          failure = store.language.localized("Couldn’t open the selected file.")
        }
      }
    }
    .alert("Restore from Backup?", isPresented: Binding(
      get: { selected != nil }, set: { if !$0 { selected = nil } }
    ), presenting: selected) { url in
      Button("Restore", role: .destructive) { restore(kind, from: url) }
      Button("Cancel", role: .cancel) {}
    } message: { url in
      Text(verbatim: url.lastPathComponent) + Text("\n\n") + Text(kind.warning)
    }
    .appRequestAlert($failure)
    .alert(notice ?? "Backup & Restore", isPresented: Binding(
      get: { notice != nil }, set: { if !$0 { notice = nil } }
    )) { Button("OK", role: .cancel) {} }
  }

  private func actions(restore: Bool) -> some View {
    ForEach(ArchiveKind.allCases, id: \.self) { item in
      Button {
        kind = item
        if restore { importing = true } else { backUp(item) }
      } label: {
        LabeledContent {
          Text(verbatim: item.suffix.uppercased())
        } label: {
          Label(item.title, systemImage: item.symbol)
        }
        .contentShape(Rectangle())
      }
      .disabled(store.isBusy || store.isSyncing)
    }
  }

  @ViewBuilder private var progress: some View {
    let status = store.transfer ?? NativeTransfer(stage: "preparing", completed: 0, total: 0)
    Section {
      if status.total > 0 {
        ProgressView(value: Double(status.completed), total: Double(status.total)) {
          Text(status.label)
        } currentValueLabel: {
          Text(verbatim: "\(status.completed) / \(status.total)").monospacedDigit()
        }
      } else {
        ProgressView(status.label)
      }
      if status.stage == "backup" {
        Button(cancelling ? "Cancelling…" : "Cancel", role: .cancel) {
          cancelling = true
          Task { await store.cancelArchive() }
        }
        .disabled(cancelling)
      }
    }
  }

  private func backUp(_ kind: ArchiveKind) {
    guard !working else { return }
    working = true
    cancelling = false
    Task {
      defer { working = false }
      do {
        let url = try await store.createArchive(kind)
        if cancelling { await store.releaseArchive() }
        else { file = PreparedExport(url: url) }
      } catch is CancellationError {
      } catch { failure = error.localizedDescription }
    }
  }

  private func restore(_ kind: ArchiveKind, from url: URL) {
    guard !working else { return }
    working = true
    Task {
      defer { working = false }
      let staged: SettingsImport
      do {
        let suffix = kind.suffix
        staged = try await Task.detached(priority: .userInitiated) {
          try SettingsImport.stage(url, extension: suffix)
        }.value
      } catch {
        failure = store.language.localized("Couldn’t open the selected file.")
        return
      }
      defer { staged.discard() }
      do {
        try await store.restoreArchive(kind, from: staged.url)
        notice = "Restore Complete"
      } catch { failure = error.localizedDescription }
    }
  }
}
