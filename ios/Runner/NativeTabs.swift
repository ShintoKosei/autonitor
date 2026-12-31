import SwiftUI

@available(iOS 26.0, *)
struct NativeTabs: View {
  enum Destination: CaseIterable { case home, accounts, settings, search }

  @EnvironmentObject private var store: AppStore
  @State var selected = Destination.home
  @State private var showingProgress = false

  var body: some View {
    Group {
      if store.snapshot != nil {
        tabsWithProgress
      } else if store.startupFailed {
        CoreUnavailableView { Task { await store.refresh() } }
      } else {
        ProgressView().task { await store.checkStartup() }
      }
    }
    .background(AppStyle.canvas.ignoresSafeArea())
    .tint(store.accent.tint)
    .preferredColorScheme(store.appearance)
    .sheet(isPresented: $showingProgress) { SyncProgressView() }
    .alert("Couldn’t Complete Request", isPresented: .init(
      get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } }
    )) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(verbatim: store.errorMessage ?? "")
    }
    .environment(\.locale, store.language.locale)
  }

  private var tabs: some View {
    TabView(selection: $selected) {
      Tab("Home", systemImage: "house", value: .home) {
        HomeView(openAccounts: { selected = .accounts }, openSync: { showingProgress = true })
          .id(store.snapshot?.activeId)
      }
      Tab("Accounts", systemImage: "person.2", value: .accounts) { AccountsView() }
      Tab("Settings", systemImage: "gear", value: .settings) { PreferencesView() }
      Tab(value: .search, role: .search) { SearchView().id(store.snapshot?.activeId) }
    }
    .tabBarMinimizeBehavior(.onScrollDown)
  }

  @ViewBuilder private var tabsWithProgress: some View {
    if #available(iOS 26.1, *) {
      tabs.tabViewBottomAccessory(isEnabled: store.isSyncing) {
        Button { showingProgress = true } label: {
          HStack {
            if store.session.status == .paused {
              Image(systemName: "pause.fill")
            } else {
              ProgressView()
            }
            Text(store.session.label).lineLimit(1)
            Spacer()
            Image(systemName: "chevron.up").foregroundStyle(AppStyle.secondary)
          }
          .padding(.horizontal, AppStyle.edge)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
    } else {
      // On 26.0 the accessory cannot be toggled without rebuilding all tabs.
      // The toolbar on Home always provides access to a running sync.
      tabs
    }
  }
}

@available(iOS 26.0, *)
struct CoreUnavailableView: View {
  var retry: (() -> Void)?

  var body: some View {
    AppFailure(
      title: "Unable to Open Autonitor",
      detail: Text("Your data couldn’t be loaded. Try again or reopen the app."),
      retry: retry
    )
  }
}
