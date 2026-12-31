import SwiftUI

@available(iOS 26.0, *)
struct AccountsView: View {
  @EnvironmentObject private var store: AppStore
  @State private var login: LoginMethod?
  @State private var managing: NativePerson?
  @State private var removing: NativePerson?
  @State private var failures: [String] = []
  @State private var refreshing = false
  @State private var selectingID: String?
  @State private var errorMessage: String?

  private var busy: Bool {
    store.isBusy || store.isSyncing || selectingID != nil
  }

  var body: some View {
    AppScreen(title: "Accounts") {
      Group {
        if let accounts = store.snapshot?.accounts {
          if accounts.isEmpty {
            AppEmptyState(
              symbol: "person.2", title: "No Accounts", detail: "Tap + to add an account."
            )
          } else {
            AppList {
              if !failures.isEmpty {
                Section("Couldn’t Refresh") {
                  ForEach(accounts.filter { failures.contains($0.id) }, id: \.id) { account in
                    Button {
                      managing = account
                    } label: {
                      Label(account.accountLabel, systemImage: "exclamationmark.triangle")
                    }
                    .disabled(busy)
                  }
                }
              }
              Section {
                ForEach(accounts, id: \.id) { person in
                  accountRow(person)
                }
              }
            }
            .refreshable { await refreshAccounts() }
          }
        } else {
          ProgressView()
        }
      }
      .toolbar {
        if !(store.snapshot?.accounts.isEmpty ?? true) {
          ToolbarItem(placement: .topBarLeading) {
            if refreshing {
              ProgressView()
            } else {
              Button("Refresh Accounts", systemImage: "arrow.clockwise") {
                Task { await refreshAccounts() }
              }
              .disabled(busy)
            }
          }
        }
        ToolbarItem(placement: .topBarTrailing) {
          Menu {
            Button("Sign In with Browser", systemImage: "globe") { login = .browser }
            Button("Enter Cookie Manually", systemImage: "keyboard") { login = .manual }
          } label: {
            Label("Add Account", systemImage: "plus")
          }
          .disabled(busy || store.snapshot == nil)
        }
      }
      .sheet(item: $login) { method in
        AddAccountSheet(method: method)
      }
      .sheet(item: $managing) { account in
        AccountCredentials(account: account) { failures.removeAll { $0 == account.id } }
      }
      .alert("Remove Account?", isPresented: .init(
        get: { removing != nil }, set: { if !$0 { removing = nil } }
      ), presenting: removing) { account in
        Button("Remove Account", role: .destructive) { remove(account.id) }
        Button("Cancel", role: .cancel) {}
      } message: { account in
        Text("This removes \(account.accountLabel) and its local history from this device. This can’t be undone.")
      }
      .alert("Couldn’t Complete Request", isPresented: .init(
        get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
      )) {
        Button("OK", role: .cancel) {}
      } message: {
        Text(verbatim: errorMessage ?? "")
      }
    }
  }

  private func accountRow(_ person: NativePerson) -> some View {
    let selected = store.active?.id == person.id
    return HStack(spacing: AppStyle.related) {
      Button {
        select(person.id)
      } label: {
        PersonRow(
          person: person, accessory: selectingID == person.id ? .loading : (selected ? .selected : .none)
        )
      }
      .buttonStyle(.plain)
      .accessibilityAddTraits(selected ? .isSelected : [])
      Menu {
        Button("Manage Cookie", systemImage: "key") { managing = person }
        Button("Remove Account", systemImage: "trash", role: .destructive) { removing = person }
      } label: {
        AppMoreLabel(title: "Manage Account")
      }
      .buttonStyle(.borderless)
    }
    .disabled(busy)
  }

  private func refreshAccounts() async {
    guard !busy, !refreshing else { return }
    refreshing = true
    defer { refreshing = false }
    do { failures = try await store.refreshAccounts() }
    catch { errorMessage = error.localizedDescription }
  }

  private func remove(_ id: String) {
    guard !busy else { return }
    Task {
      do {
        try await store.removeAccount(id)
        failures.removeAll { $0 == id }
      } catch { errorMessage = error.localizedDescription }
    }
  }

  private func select(_ id: String) {
    guard !busy, store.active?.id != id else { return }
    selectingID = id
    Task {
      defer { selectingID = nil }
      do {
        try await store.selectAccount(id)
      } catch {
        errorMessage = error.localizedDescription
      }
    }
  }
}

@available(iOS 26.0, *)
private enum LoginMethod: String, Identifiable {
  case browser, manual
  var id: String { rawValue }
}

@available(iOS 26.0, *)
private struct AddAccountSheet: View {
  @EnvironmentObject private var store: AppStore
  @Environment(\.dismiss) private var dismiss
  let method: LoginMethod
  @State private var draft = ""
  @State private var saving = false
  @State private var errorMessage: String?

  private var busy: Bool { saving || store.isBusy || store.isSyncing }

  var body: some View {
    AppScreen(title: method == .manual ? "Enter Cookie Manually" : "Sign In with Browser") {
      Group {
        switch method {
        case .browser:
          WebLoginView(
            requiredCookies: store.snapshot?.loginCookieNames ?? [],
            onConfirm: save
          )
          .disabled(busy)
        case .manual:
          AppForm {
            CookieEntry(draft: $draft)
          }
          .toolbar {
            ToolbarItem(placement: .confirmationAction) {
              Button("Add Account") { save(draft) }
                .disabled(busy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
          }
        }
      }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close", systemImage: "xmark") { dismiss() }
        }
      }
    }
    .disabled(saving)
    .interactiveDismissDisabled(saving)
    .overlay {
      if saving { ProgressView("Adding Account…") }
    }
    .alert("Couldn’t Add Account", isPresented: .init(
      get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
    )) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(verbatim: errorMessage ?? "")
    }
  }

  private func save(_ header: String) {
    guard !busy else { return }
    saving = true
    Task {
      defer { saving = false }
      do {
        try await store.addAccount(header)
        draft = ""
        dismiss()
      } catch {
        errorMessage = error.localizedDescription
      }
    }
  }
}
