import LocalAuthentication
import SwiftUI
import UniformTypeIdentifiers

extension NativePerson: Identifiable {
  var accountLabel: String { handle.isEmpty ? id : "@\(handle)" }
}

@available(iOS 26.0, *)
struct CookieEntry: View {
  @Binding var draft: String

  var body: some View {
    Section {
      TextEditor(text: $draft)
        .accessibilityLabel("Cookie")
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .privacySensitive()
    } header: {
      Text("Cookie")
    } footer: {
      Text("Paste the x.com cookie header, including auth_token, ct0, and twid.")
    }
  }
}

@available(iOS 26.0, *)
struct AccountCredentials: View {
  @EnvironmentObject private var store: AppStore
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  let account: NativePerson
  let saved: () -> Void
  @State private var draft = ""
  @State private var revealed: String?
  @State private var copied = false
  @State private var failure: String?
  @State private var working = false
  @State private var generation = 0

  private var busy: Bool { working || store.isBusy || store.isSyncing }

  var body: some View {
    AppScreen(title: "Manage Cookie") {
      AppForm {
        Section {
          PersonRow(person: account)
          if let revealed {
            if revealed.isEmpty {
              Text("No saved cookie. Enter a new one below.")
            } else {
              Text(verbatim: revealed).privacySensitive()
              Button(copied ? "Copied" : "Copy Cookie", systemImage: "doc.on.doc") {
                UIPasteboard.general.setItems(
                  [[UTType.plainText.identifier: revealed]],
                  options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)]
                )
                copied = true
              }
              Button("Hide Cookie", systemImage: "eye.slash") { conceal() }
            }
          } else {
            Button("Show Saved Cookie", systemImage: "eye") { reveal() }
              .disabled(busy)
          }
        } footer: {
          Text("Keep cookies private. Copies expire after one minute on this device.")
        }
        CookieEntry(draft: $draft)
        if let failure { AppErrorText(message: failure) }
      }
      .privacySensitive()
      .opacity(phase == .active ? 1 : 0)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close", systemImage: "xmark") { dismiss() }.disabled(working)
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") { save() }
            .disabled(busy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
      .interactiveDismissDisabled(working)
    }
    .onChange(of: phase) { _, state in
      if state == .background { conceal(); draft = "" }
    }
    .onDisappear { conceal(); draft = "" }
  }

  private func conceal() {
    generation &+= 1
    revealed = nil
    copied = false
  }

  private func reveal() {
    guard !busy else { return }
    working = true
    failure = nil
    let ticket = generation
    Task {
      defer { working = false }
      do {
        let ok = try await LAContext().evaluatePolicy(
          .deviceOwnerAuthentication,
          localizedReason: store.language.localized("Verify your identity to view the saved cookie.")
        )
        guard ok, generation == ticket else { return }
        let value = try await store.accountCookie(account.id)
        if generation == ticket { revealed = value }
      } catch let error as LAError {
        if error.code != .userCancel && error.code != .systemCancel {
          failure = store.language.localized("Couldn’t verify your identity.")
        }
      } catch { failure = error.localizedDescription }
    }
  }

  private func save() {
    guard !busy else { return }
    working = true
    failure = nil
    conceal()
    let header = draft
    Task {
      defer { working = false }
      do {
        try await store.replaceCookie(header, for: account.id)
        draft = ""
        saved()
        dismiss()
      } catch { failure = error.localizedDescription }
    }
  }
}
