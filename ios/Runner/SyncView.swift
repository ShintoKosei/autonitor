import SwiftUI

@available(iOS 26.0, *)
struct SyncPlanView: View {
  @EnvironmentObject private var store: AppStore
  @Environment(\.dismiss) private var dismiss
  let owner: String
  @State var selected: SyncPlan
  let plans: [SyncPlan]
  @State private var errorMessage: String?

  var body: some View {
    AppScreen(title: "Sync") {
      AppForm {
        Section {
          Picker("Mode", selection: $selected) {
            ForEach(plans, id: \.self) { plan in
              Text(plan.title).tag(plan)
            }
          }
          .pickerStyle(.inline)
        } footer: {
          Text(selected.detail)
        }
        if let errorMessage { AppErrorText(message: errorMessage) }
      }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel", role: .cancel) { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Start") {
            Task {
              do {
                try await store.start(owner: owner, plan: selected)
                dismiss()
              } catch { errorMessage = error.localizedDescription }
            }
          }
          .disabled(store.isBusy || store.isSyncing || !plans.contains(selected))
        }
      }
    }
    .presentationDetents([.medium, .large])
  }
}

@available(iOS 26.0, *)
private extension SyncPlan {
  var title: LocalizedStringKey {
    switch self {
    case .fast: "Fast"
    case .expert: "Expert"
    case .fastest: "Fastest"
    }
  }

  var detail: LocalizedStringKey {
    switch self {
    case .fast: "Use V1 for followers and GraphQL for following."
    case .expert: "Use V1 for both lists and fetch full profiles."
    case .fastest: "Use V1 for both lists without fetching extra profile details."
    }
  }
}

@available(iOS 26.0, *)
struct SyncProgressView: View {
  @EnvironmentObject private var store: AppStore
  @Environment(\.dismiss) private var dismiss
  @State private var errorMessage: String?
  @State private var confirmingStop = false
  @State private var acknowledging = false

  var body: some View {
    let session = store.session
    AppScreen(title: "Sync Progress") {
      AppList {
        if let id = session.scheduledOwnerId {
          Section("Scheduled Sync") {
            if let owner = store.snapshot?.accounts.first(where: { $0.id == id }) {
              PersonRow(person: owner)
            } else {
              Text(verbatim: id)
            }
          }
        }
        SyncProgressSection(session: session)
        if store.isSyncing {
          Section {
            Button(session.status == .paused ? "Resume" : "Pause") {
              perform { try await store.togglePause() }
            }
            .disabled(session.status != .paused && session.status != .running)
            Button("Stop Sync", role: .destructive) { confirmingStop = true }
          }
          .disabled(store.isBusy || session.status == .stopping)
        }
        if let owner = session.scheduledOwnerId ?? store.active?.id {
          Section {
            NavigationLink(value: owner) {
              Label("Sync Log", systemImage: "doc.text")
            }
          }
        }
        if let errorMessage { AppErrorText(message: errorMessage) }
      }
      .navigationDestination(for: String.self) { owner in
        LogViewer(syncOwner: owner)
      }
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") {
            guard session.isResult else { dismiss(); return }
            acknowledging = true
            perform {
              defer { acknowledging = false }
              try await store.acknowledge(session)
              dismiss()
            }
          }
          .disabled(acknowledging)
        }
      }
      .alert("Stop Sync?", isPresented: $confirmingStop) {
        Button("Cancel", role: .cancel) {}
        Button("Stop Sync", role: .destructive) { perform { try await store.stop() } }
      }
    }
    .presentationDetents([.medium, .large])
  }

  private func perform(_ action: @escaping () async throws -> Void) {
    Task {
      errorMessage = nil
      do { try await action() }
      catch { errorMessage = error.localizedDescription }
    }
  }
}

@available(iOS 26.0, *)
private struct SyncProgressSection: View {
  let session: NativeSession

  var body: some View {
    Section {
      VStack(alignment: .leading, spacing: AppStyle.captionGap) {
        if let overall = session.overall {
          let value = min(max(overall, 0), 1)
          LabeledContent {
            Text(value, format: .percent.precision(.fractionLength(0))).monospacedDigit()
          } label: { Text(session.label) }
          ProgressView(value: value).accessibilityLabel("Overall Progress")
        } else {
          HStack(spacing: AppStyle.related) {
            if !session.isResult && session.status != .idle { ProgressView() }
            Text(session.label)
          }
        }
      }
      if !session.isResult, let step = session.stepTitle {
        VStack(alignment: .leading, spacing: AppStyle.captionGap) {
          LabeledContent {
            if let count = session.completed {
              if let total = session.total, total > 0 {
                Text(verbatim: "\(count) / \(total)").monospacedDigit()
              } else {
                Text(count, format: .number).monospacedDigit()
              }
            }
          } label: { Text(step) }
          if let batch = session.currentBatch { Text("Batch \(batch)").foregroundStyle(AppStyle.secondary) }
          if let name = session.currentItemName, !name.isEmpty {
            Text(verbatim: name).foregroundStyle(AppStyle.secondary)
          }
        }
      }
      if let reset = session.resumeAt, !session.isResult {
        let end = Date(timeIntervalSince1970: Double(reset) / 1000)
        VStack(alignment: .leading, spacing: AppStyle.captionGap) {
          LabeledContent("Time Remaining") {
            Text(timerInterval: min(Date(), end)...end, countsDown: true)
              .monospacedDigit().fixedSize()
          }
          LabeledContent("Rate Limit Resets") { Text(end, style: .time) }
            .foregroundStyle(AppStyle.secondary)
        }
      }
      if let stages = session.stages, !stages.isEmpty {
        let done = min(max(0, Int(session.completedStages ?? 0)), stages.count)
        DisclosureGroup {
          ForEach(stages.indices, id: \.self) { index in
            let finished = index < done
            let current = stages[index] == session.stage && !finished
            let symbol = finished ? "checkmark.circle.fill" : current ? "circle.inset.filled" : "circle"
            Label {
              Text(NativeSession.stageTitle(stages[index]))
            } icon: {
              Image(systemName: symbol).foregroundStyle(current || finished ? Color.accentColor : AppStyle.secondary)
            }
            .accessibilityValue(finished ? Text("Completed") : current ? Text(session.label) : Text("Pending"))
          }
        } label: {
          LabeledContent("Sync Stages", value: "\(done) / \(stages.count)")
        }
      }
    }
  }
}

extension NativeSession {
  var isResult: Bool {
    status == .completed || status == .failed || status == .stopped
  }

  var stepTitle: LocalizedStringKey? {
    switch step {
    case "generatingRunId": "Creating Sync Record"
    case "refreshingOwnerProfile": "Refreshing Your Profile"
    case "initializingTransactionId": "Preparing Request IDs"
    case "loadingQueryIds": "Loading Query IDs"
    case "loadingExistingRelations": "Reading Saved Connections"
    case "fetchingFollowers": "Fetching Followers"
    case "fetchingFollowing": "Fetching Following"
    case "enrichingProfiles": "Fetching Profile Details"
    case "checkingRemovedRelations": "Checking Removed Connections"
    case "comparingProfiles": "Comparing Profiles"
    case "checkingMedia": "Checking Saved Images"
    case "downloadingMedia": "Downloading Images"
    case "preparingDatabaseChanges": "Preparing Changes"
    case "writingDatabaseChanges": "Writing Changes"
    case "recordingSyncLog": "Saving Sync Log"
    default: nil
    }
  }

  var label: LocalizedStringKey {
    switch status {
    case .idle: return "Ready"
    case .completed: return "Sync Complete"
    case .failed: return "Sync Failed"
    case .stopped: return "Sync Stopped"
    case .stopping: return "Stopping…"
    case .paused: return "Paused"
    case .pausing: return "Pausing…"
    case .running: break
    }
    if resumeAt != nil { return "Waiting for Rate Limit" }
    return Self.stageTitle(stage)
  }

  static func stageTitle(_ stage: String) -> LocalizedStringKey {
    switch stage {
    case "refreshingProfile": return "Refreshing Profile"
    case "initializingServices": return "Preparing Services"
    case "loadingExistingData": return "Loading Data"
    case "fetchingNetwork": return "Fetching Connections"
    case "analyzingChanges": return "Analyzing Changes"
    case "downloadingMedia": return "Downloading Media"
    case "savingResults": return "Saving Results"
    case "finalizing": return "Finishing…"
    default: return "Preparing Sync"
    }
  }
}
