import SwiftUI

@available(iOS 26.0, *)
struct AboutPreferences: View {
  private static let source = URL(string: "https://github.com/ShintoKosei/autonitor")!

  var body: some View {
    AppForm {
      Section {
        let info = Bundle.main.infoDictionary
        if let version = info?["CFBundleShortVersionString"] as? String,
           let build = info?["CFBundleVersion"] as? String {
          LabeledContent("Version", value: "\(version) (\(build))")
        }
      } footer: {
        Text("Autonitor is a free and open-source app for tracking changes to your followers and following on X.")
      }
      Section {
        Link(destination: Self.source) {
          Label("Source Code", systemImage: "chevron.left.forwardslash.chevron.right")
        }
        Link(destination: Self.source.appending(path: "issues/new")) {
          Label("Report an Issue", systemImage: "ladybug")
        }
        NavigationLink {
          LicenseList()
        } label: {
          Label("Open Source Licenses", systemImage: "doc.text")
        }
      }
    }
    .appPage(Text("About Autonitor"))
  }
}

/// Several packages may share one notice, and a package can carry many.
struct PackageNotices: Identifiable {
  let id: String
  let texts: [String]

  static func index(_ licenses: [NativeLicense], language: AppLanguage = .system) -> [PackageNotices] {
    var grouped = [String: [String]]()
    for entry in licenses {
      let packages = entry.packages.filter { !$0.isEmpty }
      if packages.isEmpty {
        grouped[language.localized("Other Notices"), default: []].append(entry.text)
      } else {
        for package in packages {
          grouped[package, default: []].append(entry.text)
        }
      }
    }
    return grouped.map { PackageNotices(id: $0.key, texts: $0.value) }
      .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
  }
}

@available(iOS 26.0, *)
struct LicenseList: View {
  @EnvironmentObject private var store: AppStore
  @State private var entries: [PackageNotices]?
  @State private var query = ""
  @State private var failure: String?

  var body: some View {
    Group {
      if let entries, !entries.isEmpty {
        let results = query.isEmpty ? entries : entries.filter { $0.id.localizedCaseInsensitiveContains(query) }
        AppList {
          ForEach(results) { item in
            NavigationLink {
              AppList {
                ForEach(item.texts.indices, id: \.self) { index in
                  Text(verbatim: item.texts[index])
                    .textSelection(.enabled)
                }
              }
              .appPage(Text(verbatim: item.id))
            } label: {
              Text(verbatim: item.id)
            }
          }
        }
        .overlay {
          if results.isEmpty {
            AppEmptyState(symbol: "magnifyingglass", title: "No Results", detail: "Try a different package name.")
          }
        }
        .searchable(text: $query, prompt: "Search Packages")
      } else if let failure {
        AppFailure(title: "Couldn’t Load Licenses", detail: Text(verbatim: failure)) {
          self.failure = nil
        }
      } else {
        ProgressView().task {
          do {
            let index = PackageNotices.index(try await store.licenses(), language: store.language)
            if index.isEmpty { failure = store.language.localized("No license notices were found.") }
            else { entries = index }
          } catch { failure = error.localizedDescription }
        }
      }
    }
    .appPage(Text("Open Source Licenses"))
  }
}
