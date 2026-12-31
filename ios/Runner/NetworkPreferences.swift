import SwiftUI

enum NetworkPane: CaseIterable {
  case transport, queries, generator

  var title: LocalizedStringKey {
    switch self {
    case .transport: "HTTP Client"
    case .queries: "GraphQL Query IDs"
    case .generator: "XClientTransactionID Generator"
    }
  }

  var symbol: String {
    switch self {
    case .transport: "arrow.left.arrow.right"
    case .queries: "curlybraces"
    case .generator: "hammer"
    }
  }
}

@available(iOS 26.0, *)
struct NetworkPreferences: View {
  @EnvironmentObject private var store: AppStore
  let pane: NetworkPane
  @State private var network: NativeNetwork?
  @State private var failure: String?

  var body: some View {
    Group {
      if let network {
        switch pane {
        case .transport:
          HTTPPreferences(original: network, draft: HTTPDraft(network))
        case .queries:
          QueryPreferences(network: network, custom: network.custom, draft: network.customIds)
        case .generator:
          TransactionGenerator(url: network.followersURL)
        }
      } else if let failure {
        AppFailure(title: "Couldn’t Load Settings", detail: Text(verbatim: failure)) {
          self.failure = nil
        }
      } else {
        ProgressView().task {
          do { network = try await store.network() }
          catch { failure = error.localizedDescription }
        }
      }
    }
    .appPage(Text(pane.title))
  }
}

private extension NativeNetwork {
  var followersURL: String {
    let ids = custom ? customIds : queryIds
    guard let id = ids["Followers"], !id.isEmpty else { return "" }
    return "https://api.x.com/graphql/\(id)/Followers"
  }
}

/// A nil key preserves the saved value for the original endpoint only.
/// Never load a stored key into the UI.
struct HTTPDraft {
  var mode: String
  var endpoint: String
  var key = ""
  var clearKey = false
  private let savedEndpoint: String
  private let hasKey: Bool

  init(_ value: NativeNetwork) {
    mode = value.mode
    endpoint = value.remoteURL
    savedEndpoint = endpoint
    hasKey = value.hasKey
  }

  var trimmed: String { endpoint.trimmingCharacters(in: .whitespacesAndNewlines) }
  var canReuseKey: Bool { hasKey && trimmed == savedEndpoint && !clearKey }
  var submittedKey: String? {
    let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
    if !value.isEmpty { return value }
    return canReuseKey ? nil : ""
  }
  var complete: Bool {
    mode != "curl_cffi" || (!trimmed.isEmpty && submittedKey != "")
  }
}

@available(iOS 26.0, *)
private struct HTTPPreferences: View {
  @EnvironmentObject private var store: AppStore
  @Environment(\.dismiss) private var dismiss
  let original: NativeNetwork
  @State var draft: HTTPDraft
  @State private var failure: String?
  @State private var confirming = false

  var body: some View {
    AppForm {
      Section {
        Picker("HTTP Client", selection: $draft.mode) {
          Text("Dio").tag("dio")
          Text("Native (Built-in)").tag("native")
          Text("curl_cffi (Remote)").tag("curl_cffi")
        }
        .labelsHidden()
        .pickerStyle(.inline)
      } footer: {
        Text("Native and remote clients support the additional sync modes.")
      }
      if draft.mode == "curl_cffi" {
        Section {
          TextField("Service URL", text: $draft.endpoint)
            .keyboardType(.URL)
            .appLiteralInput()
          SecureField(draft.canReuseKey ? "API Key (Saved)" : "API Key", text: $draft.key)
            .appLiteralInput()
            .privacySensitive()
        } header: {
          Text("Remote Service")
        } footer: {
          Text("Use a trusted HTTPS service. Requests include account credentials. Changing the URL requires a new key.")
        }
      } else if original.hasKey {
        Section {
          Toggle("Remove Saved API Key", isOn: $draft.clearKey)
        }
      }
    }
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Save") {
          if draft.mode == "curl_cffi" { confirming = true } else { save() }
        }
        .disabled(!draft.complete || store.isBusy || store.isSyncing)
      }
    }
    .disabled(store.isBusy || store.isSyncing)
    .confirmationDialog("Use this remote service?", isPresented: $confirming, titleVisibility: .visible) {
      Button("Use Remote Service") { save() }
    } message: {
      Text("Your requests and login cookies will be sent to \(draft.trimmed).")
    }
    .appRequestAlert($failure)
    .onChange(of: draft.endpoint) { draft.key = "" }
    .onChange(of: draft.mode) {
      draft.key = ""
      draft.endpoint = original.remoteURL
      draft.clearKey = false
    }
  }

  private func save() {
    Task {
      do {
        try await store.saveNetwork(mode: draft.mode, endpoint: draft.trimmed, key: draft.submittedKey)
        draft.key = ""
        dismiss()
      } catch { failure = error.localizedDescription }
    }
  }
}

@available(iOS 26.0, *)
private struct QueryPreferences: View {
  @EnvironmentObject private var store: AppStore
  @Environment(\.dismiss) private var dismiss
  @State var network: NativeNetwork
  @State var custom: Bool
  @State var draft: [String: String]
  @State private var failure: String?
  @State private var refreshing = false
  @State private var resetting = false

  var body: some View {
    AppForm {
      Section {
        Picker("Source", selection: $custom) {
          Text("API Document").tag(false)
          Text("Custom").tag(true)
        }
        if custom {
          Button("Restore Default IDs", role: .destructive) { resetting = true }
            .confirmationDialog("Replace custom IDs with built-in values?", isPresented: $resetting,
                                titleVisibility: .visible) {
              Button("Restore Default IDs", role: .destructive) { draft = network.defaults }
            }
        } else if refreshing {
          ProgressView("Refreshing…")
        } else {
          Button("Refresh API Document", systemImage: "arrow.clockwise") { refresh() }
        }
      }
      ForEach(network.operations, id: \.self) { name in
        Section {
          if custom {
            TextField("Query ID", text: Binding(
              get: { draft[name] ?? "" }, set: { draft[name] = $0 }
            ))
              .appLiteralInput()
              .accessibilityLabel(Text(verbatim: name))
          } else {
            Text(verbatim: network.queryIds[name] ?? "—").appTechnicalText()
          }
        } header: { Text(verbatim: name).textCase(nil) }
      }
    }
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Save") {
          Task {
            do {
              _ = try await store.saveQueries(custom: custom, ids: custom ? draft : [:])
              dismiss()
            } catch { failure = error.localizedDescription }
          }
        }
        .disabled(store.isBusy || store.isSyncing)
      }
    }
    .disabled(store.isBusy || store.isSyncing)
    .appRequestAlert($failure)
  }

  private func refresh() {
    refreshing = true
    Task {
      defer { refreshing = false }
      do { network = try await store.refreshQueries() }
      catch { failure = error.localizedDescription }
    }
  }
}

@available(iOS 26.0, *)
private struct TransactionGenerator: View {
  @EnvironmentObject private var store: AppStore
  @State var url: String
  @State private var method = "GET"
  @State private var count = "1"
  @State private var results: [String] = []
  @State private var task: Task<Void, Never>?
  @State private var failure: String?
  @State private var copied = false

  var body: some View {
    AppForm {
      Section {
        Picker("Method", selection: $method) {
          Text("GET").tag("GET")
          Text("POST").tag("POST")
        }
        TextField("Request URL", text: $url, axis: .vertical)
          .keyboardType(.URL)
          .appLiteralInput()
        LabeledContent("Count") {
          TextField("Count", text: $count).keyboardType(.numberPad).multilineTextAlignment(.trailing)
        }
      }
      .disabled(task != nil)
      Section {
        if task != nil {
          ProgressView(value: Double(results.count), total: Double(Int(count) ?? 1))
          Button("Cancel", role: .cancel) { task?.cancel() }
        } else {
          Button("Generate IDs", action: generate)
            .disabled((Int(count) ?? 0) < 1 || url.isEmpty)
        }
      }
      if !results.isEmpty {
        Section {
          Button(copied ? "Copied" : "Copy All", systemImage: "doc.on.doc") {
            UIPasteboard.general.string = results.joined(separator: "\n")
            copied = true
          }
          ForEach(results.indices, id: \.self) { i in
            Text(verbatim: "\(i + 1). \(results[i])").appTechnicalText()
          }
        } header: { Text("Results") }
      }
    }
    .appRequestAlert($failure)
    .onDisappear { task?.cancel() }
  }

  private func generate() {
    guard let target = Int(count), target > 0, task == nil else { return }
    copied = false
    results = []
    task = Task {
      defer { task = nil }
      do {
        while results.count < target {
          try Task.checkCancellation()
          let batch = try await store.generateIds(method: method, url: url, count: min(50, target - results.count))
          try Task.checkCancellation()
          guard !batch.isEmpty else { break }
          results.append(contentsOf: batch)
          await Task.yield()
        }
      } catch is CancellationError {
      } catch { if !Task.isCancelled { failure = error.localizedDescription } }
    }
  }
}
