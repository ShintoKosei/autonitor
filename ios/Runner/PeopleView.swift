import SwiftUI

@available(iOS 26.0, *)
struct SearchView: View {
  @EnvironmentObject private var store: AppStore
  @State private var text = ""
  @State private var filters = PeopleFilters()
  @State private var showingFilters = false
  private var term: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

  var body: some View {
    AppScreen(title: "Search") {
      Group {
        if let id = store.active?.id, term.isEmpty, !filters.hasPredicates {
          RecentSearchView(history: RecentSearches(owner: id)) { text = $0 }
            .id(store.revision)
        } else {
          let owner = store.active?.id
          PeopleList(text: term, filters: filters) { person in
            guard let owner, owner == store.active?.id else { return }
            RecentSearches(owner: owner).record(term, person: person.id)
          }
        }
      }
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button(
            "Filters",
            systemImage: filters == PeopleFilters()
              ? "line.3.horizontal.decrease.circle"
              : "line.3.horizontal.decrease.circle.fill"
          ) {
            showingFilters = true
          }
          .disabled(store.active == nil)
        }
      }
      .sheet(isPresented: $showingFilters) {
        PeopleFilterForm(draft: filters) { filters = $0 }
      }
    }
    .searchable(text: $text, prompt: "Search people")
    .onSubmit(of: .search) {
      if let id = store.active?.id { RecentSearches(owner: id).record(term) }
    }
  }
}

@available(iOS 26.0, *)
struct CategoryView: View {
  let category: String
  let title: LocalizedStringKey
  var comparison: NativeComparison? = nil

  var body: some View {
    PeopleList(category: category, comparison: comparison)
      .appPage(Text(title))
      .toolbar(.hidden, for: .tabBar)
  }
}

@available(iOS 26.0, *)
struct PeopleFilters: Equatable {
  var following: RelationFilter = .all
  var follower: RelationFilter = .all
  var verified: RelationFilter = .all
  var protection: RelationFilter = .all
  var fields: Set<NativeField> = [.restId, .screenName, .name]
  var statuses: Set<NativeStatus> = []

  var hasPredicates: Bool {
    !statuses.isEmpty || [following, follower, verified, protection].contains { $0 != .all }
  }

  var search: NativeSearch {
    NativeSearch(fields: NativeField.allCases.filter(fields.contains), protectedOnly: protection,
                 statuses: NativeStatus.allCases.filter(statuses.contains))
  }
}

private extension NativeField {
  var title: LocalizedStringKey {
    switch self {
    case .restId: "User ID"
    case .screenName: "Username"
    case .name: "Display Name"
    case .bio: "Bio"
    case .location: "Location"
    case .link: "Website"
    }
  }
}

private extension NativeStatus {
  var title: LocalizedStringKey {
    switch self {
    case .normal: "Normal"
    case .suspended: "Suspended"
    case .deactivated: "Deactivated"
    case .temporarilyRestricted: "Restricted"
    }
  }
}

@available(iOS 26.0, *)
struct PeopleFilterForm: View {
  @Environment(\.dismiss) private var dismiss
  @State var draft: PeopleFilters
  let apply: (PeopleFilters) -> Void

  var body: some View {
    AppScreen(title: "Filters") {
      AppForm {
        Section {
          filter("Following", selection: $draft.following)
          filter("Followers", selection: $draft.follower)
          filter("Verified", selection: $draft.verified)
          filter("Private Account", selection: $draft.protection)
        }
        Section("Search In") {
          ForEach(NativeField.allCases, id: \.self) { field in
            check(field.title, value: field, in: $draft.fields)
              .disabled(draft.fields == [field])
          }
        }
        Section {
          ForEach(NativeStatus.allCases, id: \.self) { status in
            check(status.title, value: status, in: $draft.statuses)
          }
        } header: {
          Text("Account Status")
        } footer: {
          Text("Leave all unchecked to include every status.")
        }
        Section {
          Button("Reset Filters") { draft = PeopleFilters() }
            .disabled(draft == PeopleFilters())
        }
      }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel", role: .cancel) { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Apply") {
            apply(draft)
            dismiss()
          }
        }
      }
    }
  }

  private func check<T: Hashable>(
    _ title: LocalizedStringKey, value: T, in values: Binding<Set<T>>
  ) -> some View {
    let checked = values.wrappedValue.contains(value)
    return Button {
      if checked { values.wrappedValue.remove(value) } else { values.wrappedValue.insert(value) }
    } label: {
      HStack {
        Text(title)
        Spacer()
        if checked { Image(systemName: "checkmark").foregroundStyle(.tint) }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(checked ? .isSelected : [])
  }

  private func filter(_ title: LocalizedStringKey, selection: Binding<RelationFilter>) -> some View {
    Picker(title, selection: selection) {
      Text("All").tag(RelationFilter.all)
      Text("Yes").tag(RelationFilter.yes)
      Text("No").tag(RelationFilter.no)
    }
  }
}

@available(iOS 26.0, *)
private struct PeopleList: View {
  @EnvironmentObject private var store: AppStore
  var text = ""
  var filters = PeopleFilters()
  var category: String? = nil
  var comparison: NativeComparison? = nil
  var onSelect: ((NativePerson) -> Void)? = nil

  var body: some View {
    if let owner = store.active {
      let request = PeopleRequest(
        ownerId: owner.id, text: category == nil ? text : "",
        following: filters.following, follower: filters.follower,
        verified: filters.verified, page: 1, category: category, comparison: comparison,
        filters: category == nil ? filters.search : nil
      )
      PeopleResults(request: request, store: store, onSelect: onSelect)
        .id(request)
        .id(store.revision)
    } else {
      AppEmptyState(
        symbol: "magnifyingglass", title: "No Account Selected",
        detail: "Select an account to search your connections."
      )
    }
  }
}

@available(iOS 26.0, *)
struct PeopleResults: View {
  let request: PeopleRequest
  @StateObject private var pager: PeoplePager
  @State private var selected: ProfileView.Source?

  private let onSelect: ((NativePerson) -> Void)?

  init(request: PeopleRequest, store: AppStore, defaults: UserDefaults = .standard,
       onSelect: ((NativePerson) -> Void)? = nil) {
    self.onSelect = onSelect
    self.request = request
    _pager = StateObject(wrappedValue: PeoplePager(request: request, store: store, defaults: defaults))
  }

  var body: some View {
    let people = pager.people
    let page = pager.page
    SocialList {
      // Several changes can belong to one person. The page owns the row
      // positions. Search only appends, so its existing identities stay put.
      ForEach(people.indices, id: \.self) { index in
        let person = people[index]
        Button {
          onSelect?(person)
          selected = page?.source(for: person, at: index) ?? .person(person)
        } label: {
          if let change = person.change {
            ProfileChangeRow(person: person, change: change)
          } else {
            SocialUserRow(person: person, query: request.text)
          }
        }
        .buttonStyle(.plain)
      }
      if request.category == nil, let page = pager.page, page.hasMore {
        if pager.failure != nil {
          failure
        } else {
          ProgressView()
            .frame(maxWidth: .infinity)
            .task(id: page.page) { pager.go(to: page.page + 1) }
        }
      }
    }
    // A page turn starts at the top. Appending search results and pushing
    // a profile keep the list identity and the reader's scroll position.
    .id(request.category == nil ? nil : pager.page?.page)
    .overlay {
      if pager.people.isEmpty { empty }
    }
    .safeAreaBar(edge: .bottom, spacing: 0) {
      if let page = pager.page, let count = page.pageCount, let total = page.totalCount, total > 0 {
        AppPageControls(
          page: page.page, pages: count, total: Text("\(total) people"),
          busy: pager.pending != nil, go: pager.go, failure: pager.failure, retry: pager.retry
        )
      }
    }
    .navigationDestination(item: $selected) { source in
      ProfileView(owner: request.ownerId, source: source)
    }
    .task(id: pager.pending) { await pager.loadPending() }
  }

  @ViewBuilder private var empty: some View {
    if pager.failure != nil {
      failure
    } else if pager.page == nil {
      ProgressView()
    } else if !request.text.isEmpty {
      AppEmptyState(
        symbol: "magnifyingglass", title: "No People Found",
        detail: "Try a different name or change the filters."
      )
    } else {
      AppEmptyState(
        symbol: "person.2", title: "No People Found",
        detail: "No one matches this list."
      )
    }
  }

  private var failure: some View {
    AppFailure(
      title: "Unable to Load People", detail: pager.failure.map { Text(verbatim: $0) },
      retry: pager.retry
    )
  }
}
