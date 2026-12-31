import SwiftUI

/// Keep only bounded terms and stable IDs. Avatars, names and relationships
/// must come from the selected account's current (possibly historical) data.
struct RecentSearches {
  let owner: String
  var defaults: UserDefaults = .standard
  private var key: String { "search.recent.\(owner)" }
  var terms: [String] { defaults.stringArray(forKey: key + ".terms") ?? [] }
  var ids: [String] { defaults.stringArray(forKey: key + ".ids") ?? [] }

  func record(_ term: String, person: String? = nil) {
    let clean = term.trimmingCharacters(in: .whitespacesAndNewlines)
    if !clean.isEmpty {
      defaults.set([clean] + terms.filter { $0 != clean }.prefix(19), forKey: key + ".terms")
    }
    if let person, !person.isEmpty {
      defaults.set([person] + ids.filter { $0 != person }.prefix(11), forKey: key + ".ids")
    }
  }

  func remove(term: String) {
    defaults.set(terms.filter { $0 != term }, forKey: key + ".terms")
  }

  func remove(person: String) {
    defaults.set(ids.filter { $0 != person }, forKey: key + ".ids")
  }

  func clear() {
    defaults.removeObject(forKey: key + ".terms")
    defaults.removeObject(forKey: key + ".ids")
  }
}

@available(iOS 26.0, *)
struct RecentSearchView: View {
  @EnvironmentObject private var store: AppStore
  let history: RecentSearches
  let search: (String) -> Void
  @State private var terms: [String] = []
  @State private var people: [NativePerson] = []
  @State private var selected: NativePerson?
  @State private var clearing = false
  @State private var failed = false
  @State private var loading = true

  var body: some View {
    Group {
      if !terms.isEmpty || !people.isEmpty || failed {
        AppList {
          if failed {
            Button("Retry") { Task { await load() } }
          }
          if !people.isEmpty {
            Section("Recently Viewed") {
              ForEach(people, id: \.id) { person in
                Button {
                  history.record("", person: person.id)
                  selected = person
                } label: {
                  PersonRow(person: person)
                }
                .buttonStyle(.plain)
                .swipeActions {
                  Button("Delete", role: .destructive) {
                    history.remove(person: person.id)
                    people.removeAll { $0.id == person.id }
                  }
                }
              }
            }
          }
          if !terms.isEmpty {
            Section("Recent Searches") {
              ForEach(terms, id: \.self) { term in
                Button {
                  history.record(term)
                  search(term)
                } label: {
                  Label { Text(verbatim: term) } icon: { Image(systemName: "clock") }
                }
                .buttonStyle(.plain)
                .swipeActions {
                  Button("Delete", role: .destructive) {
                    history.remove(term: term)
                    terms = history.terms
                  }
                }
              }
            }
          }
        }
      } else if loading {
        ProgressView()
      } else {
        AppEmptyState(symbol: "magnifyingglass", title: "Search People",
                      detail: "Enter a name or username, or choose filters.")
      }
    }
    .navigationDestination(item: $selected) { person in
      ProfileView(owner: history.owner, source: .person(person))
    }
    .toolbar {
      if !history.ids.isEmpty || !terms.isEmpty {
        ToolbarItem(placement: .topBarLeading) {
          Button("Clear") { clearing = true }
            .disabled(loading)
            .confirmationDialog("Clear recent searches and people for this account?",
                                isPresented: $clearing, titleVisibility: .visible) {
              Button("Clear Recents", role: .destructive) {
                history.clear()
                terms = []
                people = []
                failed = false
              }
            }
        }
      }
    }
    .task { await load() }
  }

  private func load() async {
    terms = history.terms
    loading = true
    failed = false
    defer { loading = false }
    let ids = history.ids
    guard !ids.isEmpty else { people = []; return }
    do {
      let result = try await store.recentPeople(owner: history.owner, ids: ids)
      people = result.filter { history.ids.contains($0.id) }
    } catch is CancellationError {
    } catch { failed = true }
  }
}
