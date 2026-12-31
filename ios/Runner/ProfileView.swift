import SafariServices
import SwiftUI

/// Loads only on first presentation or explicit retry. A child push/pop keeps
/// the result. The caller keys the view by account and store revision.
@available(iOS 26.0, *)
struct ProfileResource<Value, Content: View>: View {
  let load: () async throws -> Value
  @ViewBuilder let content: (Value) -> Content
  @State private var value: Value?
  @State private var error: String?

  var body: some View {
    if let value {
      content(value)
    } else if let error {
      AppFailure(title: "Couldn’t Load Profile Data", detail: Text(verbatim: error)) {
        self.error = nil
      }
    } else {
      ProgressView().task {
        do {
          let result = try await load()
          if !Task.isCancelled { value = result }
        } catch {
          if !Task.isCancelled { self.error = error.localizedDescription }
        }
      }
    }
  }
}

@available(iOS 26.0, *)
struct ProfileView: View {
  enum Source: Hashable {
    case person(NativePerson)
    case mention(String)
    case snapshot(NativeProfile)
  }

  let owner: String
  let source: Source
  @EnvironmentObject private var store: AppStore

  var body: some View {
    Group {
      if store.active?.id != owner {
        AppFailure(title: "Select an account and try again.")
      } else if case .snapshot(let profile) = source {
        // Never replace a dated record with a lookup of today's profile.
        ProfilePage(owner: owner, profile: profile, historical: true)
      } else {
        ProfileResource(load: read) { profile in
          ProfilePage(owner: owner, profile: profile, historical: false)
        }
      }
    }
    .id(store.revision)
    .appPage(Text("Profile"))
    .toolbar(.hidden, for: .tabBar)
  }

  private func read() async throws -> NativeProfile {
    switch source {
    case .person(let user): try await store.profile(owner: owner, id: user.id)
    case .mention(let handle): try await store.profile(owner: owner, id: "", handle: handle)
    case .snapshot(let profile): profile
    }
  }
}

@available(iOS 26.0, *)
private struct ProfilePage: View {
  let owner: String
  let profile: NativeProfile
  let historical: Bool
  @EnvironmentObject private var store: AppStore
  @Environment(\.openURL) private var openURL
  @State private var route: Route?
  @State private var panel: Panel?
  @State private var photo: ProfilePhoto?

  private enum Route: Hashable {
    case history, compare, formerHandles, mention(String)
  }

  private enum Panel: Hashable, Identifiable {
    case json, metric(ProfileMetric), browser(URL)
    var id: Self { self }
  }

  private var person: NativePerson { profile.person }

  var body: some View {
    ScrollView {
      ProfileContent(
        profile: profile, isOwner: owner == person.id,
        onMetric: { panel = .metric($0) },
        onPhoto: { photo = $0 },
        onHistory: historical ? nil : { route = .history },
        onFormerHandles: { route = .formerHandles },
        visitActions: visitActions
      )
    }
    .background(AppStyle.profileCanvas.ignoresSafeArea())
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Menu("More", systemImage: "ellipsis") {
          if !historical {
            Button("Compare Changes", systemImage: "arrow.left.arrow.right") { route = .compare }
          }
          Button("View JSON", systemImage: "curlybraces") { panel = .json }
        }
      }
    }
    .navigationDestination(item: $route) { destination in
      switch destination {
      case .history:
        ProfileHistory(owner: owner, userID: person.id, store: store)
      case .compare:
        ProfileComparison(owner: owner, userID: person.id)
      case .formerHandles:
        formerHandles
      case .mention(let handle):
        ProfileView(owner: owner, source: .mention(handle))
      }
    }
    .sheet(item: $panel) { item in
      switch item {
      case .json: ProfileJSON(json: profile.json)
      case .browser(let url): ProfileBrowser(url: url).ignoresSafeArea()
      case .metric(let field):
        ProfileMetricSheet(owner: owner, userID: person.id, field: field)
      }
    }
    .fullScreenCover(item: $photo) { PhotoViewer(photo: $0) }
  }

  private var formerHandles: some View {
    AppList {
      Section {
        ForEach(profile.formerHandles, id: \.self) { handle in
          HStack(spacing: AppStyle.related) {
            Button {
              UIPasteboard.general.string = "@\(handle)"
              route = nil
            } label: {
              HStack(spacing: AppStyle.related) {
                Text(verbatim: "@\(handle)")
                  .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "doc.on.doc").foregroundStyle(.tint)
              }
              .frame(minHeight: AppStyle.control)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Copy")
            Menu { visitActions(handle) } label: { AppMoreLabel(title: "Visit Profile") }
              .buttonStyle(.borderless)
          }
        }
      }
    }
    .appPage(Text("Former Usernames"))
  }

  @ViewBuilder
  private func visitActions(_ handle: String) -> some View {
    if let app = ProfileLinks.profile(handle, app: true) {
      Button("Open in X") {
        openURL(app) { opened in
          if !opened { store.errorMessage = store.language.localized("Couldn’t open X. Try the browser instead.") }
        }
      }
    }
    if handle != person.handle {
      Button("Open in Autonitor") { route = .mention(handle) }
    }
    if let url = ProfileLinks.profile(handle) {
      Button("Open @\(handle) in Browser") { panel = .browser(url) }
    }
    if handle == person.handle, let url = ProfileLinks.byID(person.id) {
      Button("Open by User ID") { panel = .browser(url) }
    }
  }
}

@available(iOS 26.0, *)
private struct ProfileJSON: View {
  let json: String
  @Environment(\.dismiss) private var dismiss
  @State private var copied = false

  var body: some View {
    AppScreen(title: "JSON") {
      ScrollView {
        Text(verbatim: json)
          .monospaced()
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(AppStyle.edge)
      }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Done", role: .close) { dismiss() }
        }
        ToolbarItem(placement: .primaryAction) {
          Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
            UIPasteboard.general.string = json
            copied = true
          }
        }
      }
    }
  }
}

/// An explicit browser choice must not resolve back to the X app via a universal link.
private struct ProfileBrowser: UIViewControllerRepresentable {
  let url: URL

  func makeUIViewController(context: Context) -> SFSafariViewController {
    SFSafariViewController(url: url)
  }

  func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
