import SwiftUI

@available(iOS 26.0, *)
struct PreferencesView: View {
  @EnvironmentObject private var store: AppStore

  var body: some View {
    AppScreen(title: "Settings") {
      AppForm {
        if let settings = store.snapshot?.preferences {
          Section("General") {
            Picker(selection: store.preference(\.language, in: settings)) {
              ForEach(AppLanguage.allCases, id: \.self) { language in
                language.title.tag(language)
              }
            } label: {
              Label("Language", systemImage: "globe")
            }
            NavigationLink {
              AccentPreferences()
            } label: {
              LabeledContent {
                Text(settings.accent.title)
              } label: {
                Label("Accent Color", systemImage: "paintpalette")
              }
            }
            Picker(selection: store.preference(\.appearance, in: settings)) {
              Text("System").tag(Appearance.system)
              Text("Light").tag(Appearance.light)
              Text("Dark").tag(Appearance.dark)
            } label: {
              Label("Appearance", systemImage: "circle.lefthalf.filled")
            }
            ScheduleLink(controller: store.schedule)
          }
          .pickerStyle(.navigationLink)
          .disabled(store.isBusy || store.isSyncing)
          Section("API Requests") {
            ForEach(NetworkPane.allCases, id: \.self) { pane in
              NavigationLink {
                NetworkPreferences(pane: pane)
              } label: {
                Label(pane.title, systemImage: pane.symbol)
              }
            }
          }
          Section("Storage") {
            NavigationLink {
              MediaPreferences()
            } label: {
              Label("Saved Media", systemImage: "photo.on.rectangle")
            }
            NavigationLink {
              BackupPreferences()
            } label: {
              Label("Backup & Restore", systemImage: "externaldrive")
            }
          }
        }
        Section("Diagnostics") {
          NavigationLink {
            LogViewer()
          } label: {
            Label("Logs", systemImage: "doc.text")
          }
        }
        Section {
          NavigationLink {
            AboutPreferences()
          } label: {
            Label("About Autonitor", systemImage: "info.circle")
          }
        }
      }
    }
  }
}

@available(iOS 26.0, *)
struct AccentPreferences: View {
  @EnvironmentObject private var store: AppStore

  var body: some View {
    AppForm {
      if let settings = store.snapshot?.preferences {
        Picker("Accent Color", selection: store.preference(\.accent, in: settings)) {
          ForEach(AppAccent.allCases, id: \.self) { accent in
            Label {
              Text(accent.title)
            } icon: {
              Image(systemName: accent.tint == nil ? "circle.dotted" : "circle.fill")
                .foregroundStyle(accent.tint ?? .primary)
            }
            .tag(accent)
          }
        }
        .labelsHidden()
        .pickerStyle(.inline)
        .disabled(store.isBusy || store.isSyncing)
      }
    }
    .appPage(Text("Accent Color"))
  }
}

@available(iOS 26.0, *)
struct MediaPreferences: View {
  @EnvironmentObject private var store: AppStore
  @State private var handle = ""
  @State private var handleError: String?
  @FocusState private var enteringHandle: Bool

  var body: some View {
    AppForm {
      if let settings = store.snapshot?.preferences {
        Section {
          Toggle("Save Avatars", isOn: store.preference(\.saveAvatars, in: settings))
          Picker("Avatar Quality", selection: store.preference(\.quality, in: settings)) {
            Text("Low").tag(ImageQuality.low)
            Text("High").tag(ImageQuality.high)
          }
          .pickerStyle(.navigationLink)
          .disabled(!settings.saveAvatars)
        }
        Section {
          Toggle("Save Banners", isOn: store.preference(\.saveBanners, in: settings))
        }
        Section {
          Picker("Save Media For", selection: store.preference(\.scope, in: settings)) {
            ForEach(MediaScope.allCases, id: \.self) { scope in
              Text(scope.title).tag(scope)
            }
          }
          .pickerStyle(.navigationLink)
        } footer: {
          Text("Changes apply to future syncs. Previously saved images are kept.")
        }
        if settings.scope == .trustedCircle {
          trustedCircle(settings)
        }
      }
    }
    .disabled(store.isBusy || store.isSyncing)
    .appPage(Text("Saved Media"))
  }

  private func trustedCircle(_ settings: NativePreferences) -> some View {
    Section {
      ForEach(settings.seedHandles, id: \.self) { name in
        Text(verbatim: "@\(name)")
          .swipeActions {
            Button("Remove", systemImage: "trash", role: .destructive) {
              changeHandles(settings.seedHandles.filter { $0 != name })
            }
          }
      }
      if settings.seedHandles.count < settings.seedLimit {
        HStack(spacing: AppStyle.related) {
          TextField("Username", text: $handle)
            .appLiteralInput()
            .keyboardType(.twitter)
            .submitLabel(.done)
            .focused($enteringHandle)
            .onChange(of: handle) { handleError = nil }
            .onSubmit { add(to: settings) }
          Button("Add") { add(to: settings) }
            .buttonStyle(.borderless)
            .disabled(handle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        if let handleError { AppErrorText(message: handleError) }
      }
    } header: {
      Text("Trusted Circle")
    } footer: {
      Text("Includes people followed by any account on this device or by the usernames above. Add up to \(settings.seedLimit) usernames. Their following lists are cached for 7 days.")
    }
  }

  private func add(to settings: NativePreferences) {
    guard !handle.isEmpty else { return }
    changeHandles(settings.seedHandles + [handle], adding: true)
  }

  private func changeHandles(_ names: [String], adding: Bool = false) {
    Task {
      guard var updated = store.snapshot?.preferences, updated.scope == .trustedCircle else { return }
      let previous = updated.seedHandles
      updated.seedHandles = names
      do {
        try await store.save(updated)
        if adding, store.snapshot?.preferences.seedHandles == previous {
          handleError = store.language.localized("Enter a different username.")
        } else {
          handleError = nil
          if adding { handle = ""; enteringHandle = false }
        }
      } catch { store.errorMessage = error.localizedDescription }
    }
  }
}

private extension MediaScope {
  var title: LocalizedStringKey {
    switch self {
    case .all: "Everyone"
    case .followingOnly: "Following Only"
    case .mutualOnly: "Mutuals Only"
    case .trustedCircle: "Trusted Circle"
    }
  }
}

@available(iOS 26.0, *)
private extension AppStore {
  func preference<Value>(
    _ key: WritableKeyPath<NativePreferences, Value>, in settings: NativePreferences
  ) -> Binding<Value> {
    Binding {
      (self.snapshot?.preferences ?? settings)[keyPath: key]
    } set: { value in
      Task {
        guard var updated = self.snapshot?.preferences else { return }
        updated[keyPath: key] = value
        do { try await self.save(updated) }
        catch { self.errorMessage = error.localizedDescription }
      }
    }
  }
}
