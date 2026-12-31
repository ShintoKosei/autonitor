import SwiftUI

/// Freeze the target(s) and latest ID together at the time of confirmation.
struct RunChange {
  let operation: RunOperation
  let ids: [String]
  let latest: String

  var title: LocalizedStringKey {
    switch operation {
    case .view: "View Snapshot"
    case .rollback: "Roll Back"
    case .delete: "Delete Records"
    }
  }

  var message: Text {
    switch operation {
    case .view: Text("Temporarily view \(ids[0])? You can return to the latest snapshot at any time.")
    case .rollback: Text("Roll back to \(ids[0])? All later changes and sync records will be permanently removed.")
    case .delete: Text("Delete \(ids.count) sync records? Their dates will no longer be available in history. This can’t be undone.")
    }
  }
}

extension NativeRun {
  var date: Date { Date(timeIntervalSince1970: Double(timestampMs) / 1000) }
}

@available(iOS 26.0, *)
struct RunHistory: View {
  enum Mode: String, Identifiable {
    case manage, compare
    var id: String { rawValue }
  }

  @EnvironmentObject private var store: AppStore
  @Environment(\.dismiss) private var dismiss
  let owner: String
  let mode: Mode
  let compare: (NativeComparison) -> Void
  @State private var runs: [NativeRun]?
  @State private var failure: String?
  @State private var working = false
  @State private var selecting = false
  @State private var selection: Set<String> = []
  @State private var change: RunChange?

  private var latest: String? { runs?.first?.id }
  private var viewing: String? { store.snapshot?.viewingRun }
  private var busy: Bool { working || store.isSyncing || store.isBusy }
  private var available: [NativeRun] {
    (runs ?? []).filter { $0.id != latest && $0.id != viewing }
  }

  var body: some View {
    AppScreen(title: mode == .compare ? "Compare with Latest" : "Sync History") {
      Group {
        if let runs {
          if runs.isEmpty || (mode == .compare && runs.count < 2) {
            AppEmptyState(symbol: "clock", title: "No Earlier Snapshots",
                          detail: "At least two snapshots are needed to compare.")
          } else if mode == .compare {
            comparisonPicker(runs)
          } else {
            managementList(runs)
          }
        } else if let failure {
          AppFailure(title: "Couldn’t Load History", detail: Text(verbatim: failure)) {
            Task { await load() }
          }
        } else {
          ProgressView()
        }
      }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          if selecting {
            Button("Cancel") { endSelection() }
          } else {
            Button("Close", systemImage: "xmark") { dismiss() }
          }
        }
        ToolbarItem(placement: .primaryAction) {
          if working {
            ProgressView()
          } else if mode == .manage && !available.isEmpty {
            if selecting {
              Button("Delete", systemImage: "trash", role: .destructive) {
                prepare(.delete, ids: available.map(\.id).filter(selection.contains))
              }
              .disabled(selection.isEmpty)
            } else {
              Button("Select") { selecting = true }
            }
          }
        }
      }
      .disabled(busy)
      .interactiveDismissDisabled(working)
      .task { if runs == nil { await load() } }
      .alert(change?.title ?? "Sync History", isPresented: .init(
        get: { change != nil }, set: { if !$0 { change = nil } }
      ), presenting: change) { change in
        Button(change.title, role: change.operation == .view ? nil : .destructive) {
          Task { await apply(change) }
        }
        Button("Cancel", role: .cancel) {}
      } message: { change in
        change.message
      }
      .alert("Couldn’t Complete Request", isPresented: .init(
        get: { runs != nil && failure != nil }, set: { if !$0 { failure = nil } }
      )) {
        Button("OK", role: .cancel) {}
      } message: {
        Text(verbatim: failure ?? "")
      }
    }
  }

  private func comparisonPicker(_ runs: [NativeRun]) -> some View {
    AppList {
      if let latest = runs.first {
        Section("Latest") { RunLabel(run: latest) }
      }
      Section("Compare From") {
        ForEach(runs.dropFirst().filter { viewing == nil || $0.id == viewing }, id: \.id) { run in
          Button {
            Task { await startComparison(run) }
          } label: {
            RunLabel(run: run)
          }
          .buttonStyle(.plain)
        }
      }
    }
  }

  private func managementList(_ runs: [NativeRun]) -> some View {
    AppList {
      if let viewing {
        Section {
          Button("Return to Latest") {
            if let latest { Task { await apply(RunChange(operation: .view, ids: [latest], latest: latest)) } }
          }
        } footer: {
          Text("Viewing snapshot \(viewing)")
        }
      }
      if selecting {
        Button(selection.count == available.count ? "Deselect All" : "Select All") {
          selection = selection.count == available.count ? [] : Set(available.map(\.id))
        }
      }
      Section {
        ForEach(runs, id: \.id) { run in
          let current = run.id == latest
          let viewed = run.id == viewing
          if selecting {
            Button {
              if !selection.insert(run.id).inserted { selection.remove(run.id) }
            } label: {
              RunLabel(run: run, symbol: selection.contains(run.id) ? "checkmark.circle.fill" : "circle")
            }
            .buttonStyle(.plain)
            .disabled(current || viewed)
            .accessibilityAddTraits(selection.contains(run.id) ? .isSelected : [])
          } else {
            HStack(spacing: AppStyle.related) {
              RunLabel(run: run, symbol: current ? "checkmark.circle" : (viewed ? "eye" : "clock"))
              Menu {
                if !current && !viewed {
                  Button("View Snapshot", systemImage: "eye") { prepare(.view, ids: [run.id]) }
                }
                if !current && (viewing == nil || viewed) {
                  Button("Compare with Latest", systemImage: "arrow.left.arrow.right") {
                    Task { await startComparison(run) }
                  }
                }
                Button("Copy Run ID", systemImage: "doc.on.doc") { UIPasteboard.general.string = run.id }
                if !current && !viewed {
                  Divider()
                  Button("Roll Back", systemImage: "arrow.uturn.backward", role: .destructive) {
                    prepare(.rollback, ids: [run.id])
                  }
                  Button("Delete Record", systemImage: "trash", role: .destructive) {
                    prepare(.delete, ids: [run.id])
                  }
                }
              } label: {
                AppMoreLabel(title: "Snapshot Actions")
              }
              .buttonStyle(.borderless)
            }
            .accessibilityHint(current ? "Latest" : (viewed ? "Viewing" : ""))
          }
        }
      }
    }
  }

  private func prepare(_ operation: RunOperation, ids: [String]) {
    guard let latest, !ids.isEmpty else { return }
    change = RunChange(operation: operation, ids: ids, latest: latest)
  }

  private func endSelection() {
    selection.removeAll()
    selecting = false
  }

  private func load() async {
    failure = nil
    do { runs = try await store.runs(owner: owner) }
    catch is CancellationError { dismiss() }
    catch { failure = error.localizedDescription }
  }

  private func startComparison(_ run: NativeRun) async {
    guard !busy else { return }
    working = true
    defer { working = false }
    do {
      let result = try await store.compare(owner: owner, from: run.id)
      compare(result)
      dismiss()
    } catch is CancellationError { dismiss() }
    catch { failure = error.localizedDescription }
  }

  private func apply(_ change: RunChange) async {
    guard !busy else { return }
    working = true
    defer { working = false }
    do {
      try await store.changeRuns(owner: owner, change: change)
      if change.operation == .delete {
        endSelection()
        await load()
      } else {
        dismiss()
      }
    } catch {
      endSelection()
      await load()
      failure = error.localizedDescription
    }
  }
}
