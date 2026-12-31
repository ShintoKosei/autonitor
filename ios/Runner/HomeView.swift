import SwiftUI

@available(iOS 26.0, *)
struct HomeView: View {
  @EnvironmentObject private var store: AppStore
  let openAccounts: () -> Void
  let openSync: () -> Void
  @State private var choosingPlan = false
  @State private var profile: NativePerson?
  @State private var history: RunHistory.Mode?
  @State private var comparison: NativeComparison?
  @State private var comparing = false

  var body: some View {
    AppScreen(title: "Home") {
      Group {
        if let account = store.active, let snapshot = store.snapshot {
          AppList {
            Section {
              HStack(spacing: AppStyle.related) {
                Button { profile = account } label: {
                  PersonRow(person: account)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button(action: openAccounts) {
                  Image(systemName: "arrow.left.arrow.right")
                    .frame(minWidth: AppStyle.control, minHeight: AppStyle.control)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Switch Accounts")
                .buttonStyle(.borderless)
              }
              if snapshot.lastUpdate != nil {
                categoryRows(Report.totals, snapshot)
              }
            } footer: {
              if let update = snapshot.lastUpdate, let date = parseUpdate(update) {
                Text("Last synced \(date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(store.language.locale)))")
              }
            }
            if let viewing = snapshot.viewingRun {
              Section {
                Button("Return to Latest") {
                  Task { await store.returnToLatest(owner: account.id) }
                }
                .disabled(store.isBusy || store.isSyncing)
              } footer: {
                Text("Viewing snapshot \(viewing)")
                Text("Return to the latest snapshot before syncing.")
              }
            }
            if snapshot.lastUpdate != nil {
              if let comparison {
                Section {
                  categoryRows(Report.overview, snapshot, comparison)
                  Button("End Comparison") { self.comparison = nil }
                } header: {
                  Text("Comparison")
                } footer: {
                  Text(verbatim: "\(comparison.fromId) → \(comparison.toId)")
                }
              }
              Section("Changes") { categoryRows(Report.changes, snapshot, comparison) }
              Section("Account Status") { categoryRows(Report.statuses, snapshot, comparison) }
            } else {
              Section {
                Button("Sync Now", systemImage: "arrow.triangle.2.circlepath", action: showSync)
                  .disabled(store.isBusy || snapshot.viewingRun != nil || store.isSyncing)
              } footer: {
                Text("Sync this account to see followers and changes.")
              }
            }
            if store.session.status == .failed || store.session.status == .stopped {
              Button(action: openSync) { Text(store.session.label) }
            }
          }
          .refreshable { await store.refresh() }
          .toolbar {
            if snapshot.lastUpdate != nil {
              ToolbarItem(placement: .topBarLeading) {
                if comparing {
                  ProgressView()
                } else {
                  Menu {
                    Button("Sync History", systemImage: "clock") { history = .manage }
                    if snapshot.viewingRun == nil {
                      Button("Compare Last Two", systemImage: "arrow.left.arrow.right") {
                        startComparison(account.id)
                      }
                      Button("Choose Snapshot", systemImage: "calendar") { history = .compare }
                    } else {
                      Button("Compare with Latest", systemImage: "arrow.left.arrow.right") {
                        startComparison(account.id)
                      }
                    }
                    if comparison != nil {
                      Button("End Comparison", systemImage: "xmark") { comparison = nil }
                    }
                  } label: {
                    Label("Sync History", systemImage: "clock.arrow.circlepath")
                  }
                  .disabled(store.isBusy || store.isSyncing)
                }
              }
            }
            ToolbarItem(placement: .topBarTrailing) {
              if store.isSyncing {
                Button("Sync Progress", systemImage: "chart.bar", action: openSync)
              } else if snapshot.lastUpdate != nil {
                Button("Sync", systemImage: "arrow.triangle.2.circlepath", action: showSync)
                  .disabled(store.isBusy || comparing || snapshot.viewingRun != nil)
              }
            }
          }
          .navigationDestination(item: $profile) { person in
            ProfileView(owner: person.id, source: .person(person))
          }
          .onChange(of: store.revision) { comparison = nil }
          .onChange(of: store.isSyncing) { if store.isSyncing { comparison = nil } }
          .sheet(item: $history) { mode in
            RunHistory(owner: account.id, mode: mode) { comparison = $0 }
          }
          .sheet(isPresented: $choosingPlan) {
            SyncPlanView(owner: account.id, selected: snapshot.plan, plans: snapshot.availablePlans)
          }
        } else {
          AppEmptyState(
            symbol: "house",
            title: "No Accounts",
            detail: "Add an X account to see followers and changes.",
            action: ("View Accounts", openAccounts)
          )
        }
      }
    }
  }

  private func startComparison(_ owner: String) {
    guard !comparing else { return }
    comparing = true
    Task {
      defer { comparing = false }
      do {
        let value = try await store.compare(owner: owner, from: nil)
        if !store.isSyncing { comparison = value }
      } catch is CancellationError {
      } catch { store.errorMessage = error.localizedDescription }
    }
  }

  private func showSync() {
    if store.isSyncing { openSync() } else { choosingPlan = true }
  }

  private func parseUpdate(_ value: String) -> Date? {
    (try? Date(value, strategy: .iso8601.time(includingFractionalSeconds: true)))
      ?? (try? Date(value, strategy: .iso8601))
  }

  private func categoryRows(
    _ reports: [Report], _ snapshot: CoreSnapshot, _ comparison: NativeComparison? = nil
  ) -> some View {
    ForEach(reports, id: \.key) { report in
      NavigationLink {
        CategoryView(category: report.key, title: report.title, comparison: comparison)
      } label: {
        LabeledContent {
          Text((comparison?.counts ?? snapshot.counts)[report.key, default: 0], format: .number).monospacedDigit()
        } label: {
          Label { Text(report.title) } icon: { Image(systemName: report.symbol) }
        }
      }
    }
  }
}

@available(iOS 26.0, *)
struct Report {
  let key: String
  let title: LocalizedStringKey
  let symbol: String

  init(_ key: String, _ title: LocalizedStringKey, _ symbol: String) {
    self.key = key
    self.title = title
    self.symbol = symbol
  }

  static let totals = [
    Report("followers", "Followers", "person.2"),
    Report("following", "Following", "person.crop.circle.badge.checkmark"),
  ]
  static let overview = [
    Report("gained_followers", "Gained Followers", "person.badge.plus"),
    Report("lost_followers", "Lost Followers", "person.badge.minus"),
    Report("gained_following", "New Following", "person.crop.circle.badge.plus"),
    Report("lost_following", "No Longer Following", "person.crop.circle.badge.minus"),
    Report("profile_changed", "Profile Changes", "person.text.rectangle"),
  ]
  static let changes = [
    Report("profile_update", "Profile Updates", "person.text.rectangle"),
    Report("new_followers_following", "New Connections", "person.badge.plus"),
    Report("be_followed_back", "Followed You Back", "arrowshape.turn.up.left"),
    Report("followed_back", "You Followed Back", "arrowshape.turn.up.right"),
    Report("normal_unfollowed", "Unfollowed You", "person.badge.minus"),
    Report("self_unfollowed", "You Unfollowed", "person.crop.circle.badge.minus"),
    Report("mutual_unfollowed", "Mutual Unfollows", "person.2.slash"),
    Report("oneway_unfollowed", "One-Way Unfollows", "person.slash"),
  ]
  static let statuses = [
    Report("locked", "Went Private", "lock"),
    Report("unlocked", "Went Public", "lock.open"),
    Report("temporarily_restricted", "Restricted", "exclamationmark.triangle"),
    Report("suspended", "Suspended", "nosign"),
    Report("deactivated", "Deactivated", "person.crop.circle.badge.xmark"),
    Report("recovered", "Recovered", "arrow.uturn.backward"),
    Report("other_reasons", "Other Changes", "ellipsis.circle"),
  ]
}
