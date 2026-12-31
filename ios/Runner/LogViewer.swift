import SwiftUI
import UniformTypeIdentifiers

/// Keep the same ring-buffer window as the core. Row IDs survive rotation
/// so a reader can scroll back while a sync is producing new lines.
struct LogWindow {
  private(set) var first: Int64 = 0
  private(set) var next: Int64 = 0
  private(set) var lines: [String] = []

  func rowIDs(newestFirst: Bool) -> [Int64] {
    let ids = first..<next
    return newestFirst ? Array(ids.reversed()) : Array(ids)
  }

  mutating func append(_ page: NativeLogPage) {
    guard page.next >= next, page.first <= page.next else { return }
    let from = page.next - Int64(page.lines.count)
    if from == page.first {
      lines = page.lines
    } else if from == next, page.first >= first, page.first <= next {
      lines.removeFirst(Int(page.first - first))
      lines.append(contentsOf: page.lines)
    } else { return }
    first = page.first
    next = page.next
  }
}

@available(iOS 26.0, *)
struct LogViewer: View {
  /// Sync progress shares the reader but never offers global file operations.
  var syncOwner: String? = nil
  @EnvironmentObject private var store: AppStore
  @Environment(\.scenePhase) private var phase
  @State private var window = LogWindow()
  @State private var loading = true
  @State private var clearing = false
  @State private var paused = false
  @State private var failure: String?
  @State private var notice: LocalizedStringKey?
  @State private var file: PreparedExport?

  var body: some View {
    Group {
      if loading {
        ProgressView()
      } else if window.lines.isEmpty {
        AppEmptyState(symbol: "doc.text", title: "No Logs", detail: "New events will appear here.")
      } else {
        let visible = window
        AppList {
          ForEach(visible.rowIDs(newestFirst: syncOwner != nil), id: \.self) { id in
            let offset = Int(id - visible.first)
            HStack(alignment: .top, spacing: AppStyle.related) {
              Text(verbatim: String(offset + 1))
                .foregroundStyle(AppStyle.secondary)
              Text(verbatim: visible.lines[offset])
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .appTechnicalText()
          }
        }
      }
    }
    .appPage(syncOwner == nil ? Text("Logs") : Text("Sync Log"))
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Menu("More", systemImage: "ellipsis") {
          Button("Copy Visible Logs", systemImage: "doc.on.doc") {
            let lines = syncOwner == nil ? window.lines : Array(window.lines.reversed())
            UIPasteboard.general.setItems(
              [[UTType.plainText.identifier: lines.joined(separator: "\n")]],
              options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)]
            )
            notice = "Copied"
          }
          .disabled(window.lines.isEmpty)
          if syncOwner == nil {
            Button("Export Full Log", systemImage: "square.and.arrow.up") {
              Task {
                do { file = PreparedExport(url: try await store.exportLogs()) }
                catch { failure = error.localizedDescription }
              }
            }
            Divider()
            Button("Clear Logs", systemImage: "trash", role: .destructive) { clearing = true }
          }
        }
        .disabled(store.isBusy || paused)
      }
    }
    .task(id: phase == .active && !paused && file == nil) {
      // A UIKit-hosted scene may still be inactive when this view appears.
      // Always fetch the initial window. Only poll while in the foreground.
      guard !paused, file == nil, loading || phase == .active else { return }
      do {
        while !Task.isCancelled {
          let page = try await store.logs(since: window.next, syncOwner: syncOwner)
          try Task.checkCancellation()
          if window.next != page.next || window.first != page.first || loading { window.append(page) }
          loading = false
          guard phase == .active, syncOwner == nil || store.isSyncing else { return }
          try await Task.sleep(for: .seconds(1))
        }
      } catch is CancellationError {
      } catch {
        if !Task.isCancelled { loading = false; failure = error.localizedDescription }
      }
    }
    .alert("Clear Logs?", isPresented: $clearing) {
      Button("Clear Logs", role: .destructive) {
        paused = true
        Task {
          defer { paused = false }
          do { try await store.clearLogs(); window = LogWindow() }
          catch { failure = error.localizedDescription }
        }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("This clears the visible entries and saved log file.")
    }
    .sheet(item: $file, onDismiss: { Task { await store.releaseLogs() } }) { export in
      SettingsFileExporter(file: export) { saved in
        file = nil
        if saved { notice = "Log Exported" }
      }
    }
    .appRequestAlert($failure)
    .alert(notice ?? "Logs", isPresented: Binding(
      get: { notice != nil }, set: { if !$0 { notice = nil } }
    )) { Button("OK", role: .cancel) {} }
  }
}
