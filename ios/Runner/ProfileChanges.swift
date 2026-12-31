import SwiftUI

/// Diff by extended grapheme cluster. Use whole values for long fields to
/// bound the cost of comparing unrelated text while scrolling a report.
struct ProfileTextEdit {
  let before: AttributedString
  let after: AttributedString

  init(_ old: String, _ new: String) {
    let a = Array(old), b = Array(new)
    var removed = IndexSet(), inserted = IndexSet()
    if a.count + b.count <= 1024 {
      for edit in b.difference(from: a) {
        switch edit {
        case .remove(let offset, _, _): removed.insert(offset)
        case .insert(let offset, _, _): inserted.insert(offset)
        }
      }
    } else {
      removed.insert(integersIn: a.indices)
      inserted.insert(integersIn: b.indices)
    }
    before = Self.render(a, changes: removed, deleting: true)
    after = Self.render(b, changes: inserted, deleting: false)
  }

  private static func render(_ text: [Character], changes: IndexSet, deleting: Bool) -> AttributedString {
    var result = AttributedString()
    var start = 0
    for range in changes.rangeView {
      result.append(AttributedString(String(text[start..<range.lowerBound])))
      var part = AttributedString(String(text[range]))
      if deleting {
        part.strikethroughStyle = .single
        part.foregroundColor = .red
      } else {
        part.inlinePresentationIntent = .stronglyEmphasized
        part.foregroundColor = .accentColor
      }
      result.append(part)
      start = range.upperBound
    }
    result.append(AttributedString(String(text[start...])))
    return result
  }
}

@available(iOS 26.0, *)
struct ProfileChangeRow: View {
  let person: NativePerson
  let change: NativeChange
  var onPhoto: ((ProfilePhoto) -> Void)? = nil

  var body: some View {
    VStack(alignment: .leading, spacing: AppStyle.related) {
      PersonRow(person: person)
      ProfileEdits(change: change, onPhoto: onPhoto)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .multilineTextAlignment(.leading)
    .contentShape(Rectangle())
  }
}

@available(iOS 26.0, *)
private struct ProfileEdits: View {
  let change: NativeChange
  let onPhoto: ((ProfilePhoto) -> Void)?

  var body: some View {
    VStack(alignment: .leading, spacing: AppStyle.related) {
      ForEach(change.edits.indices, id: \.self) { index in
        ProfileEditRow(edit: change.edits[index], onPhoto: onPhoto)
      }
    }
  }
}

@available(iOS 26.0, *)
private struct ProfileEditRow: View {
  @EnvironmentObject private var store: AppStore
  let edit: NativeEdit
  let onPhoto: ((ProfilePhoto) -> Void)?

  private var label: Text {
    switch edit.field {
    case "name": Text("Name")
    case "screen_name": Text("Username")
    case "bio": Text("Bio")
    case "location": Text("Location")
    case "link", "url": Text("Website")
    case "professional_category": Text("Professional Category")
    case "work_experiences": Text("Work Experience")
    case "birthdate": Text("Birthday")
    case "is_protected": Text("Protected")
    case "is_verified": Text("Verified")
    case "avatar": Text("Profile Picture")
    case "banner": Text("Profile Banner")
    case "parody_commentary_fan_label": Text("Account Label")
    case "automated_screen_name": Text("Automated By")
    default: Text(verbatim: edit.field)
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: AppStyle.captionGap) {
      label.font(AppStyle.detail.weight(.semibold))
      if edit.field == "avatar" || edit.field == "banner" {
        HStack(alignment: .top, spacing: AppStyle.related) {
          photo("Before", edit.before, edit.beforePath)
          Image(systemName: "arrow.forward").foregroundStyle(AppStyle.secondary)
          photo("After", edit.after, edit.afterPath)
        }
      } else {
        let delta = ProfileTextEdit(display(edit.before), display(edit.after))
        line("Before", value: delta.before)
        line("After", value: delta.after)
      }
    }
  }

  private func display(_ value: String) -> String {
    if edit.field == "is_protected" || edit.field == "is_verified" {
      return value == "true" || value == "1" ? store.language.localized("Yes") : store.language.localized("No")
    }
    if edit.field == "screen_name", !value.isEmpty { return "@\(value)" }
    return value
  }

  private func line(_ title: LocalizedStringKey, value: AttributedString) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: AppStyle.related) {
      Text(title).font(.footnote).foregroundStyle(AppStyle.secondary)
        .fixedSize(horizontal: true, vertical: false)
      Group {
        if value.characters.isEmpty {
          Text("Not Set").foregroundStyle(AppStyle.secondary)
        } else {
          Text(value)
        }
      }
      .font(AppStyle.detail)
      .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func photo(_ title: LocalizedStringKey, _ value: String, _ path: String?) -> some View {
    let avatar = edit.field == "avatar"
    let photo = ProfilePhoto(path: path, url: value, isAvatar: avatar)
    return VStack(alignment: .leading, spacing: AppStyle.captionGap) {
      Text(title)
      if path == nil {
        Text(value.isEmpty ? "Not Set" : "Image Not Saved")
      } else if let onPhoto {
        Button { onPhoto(photo) } label: { preview(photo) }
          .buttonStyle(.plain)
          .accessibilityLabel(title)
      } else {
        preview(photo)
      }
    }
    .font(.footnote)
    .foregroundStyle(AppStyle.secondary)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func preview(_ photo: ProfilePhoto) -> some View {
    Color.clear
      .aspectRatio(photo.isAvatar ? 1 : 3, contentMode: .fit)
      .frame(maxWidth: photo.isAvatar ? AppStyle.identityHeight : .infinity)
      .overlay { ProfileImage(photo: photo) }
      .clipShape(RoundedRectangle(cornerRadius: photo.isAvatar ? AppStyle.identityHeight : AppStyle.captionGap))
  }
}

@available(iOS 26.0, *)
struct ProfileComparison: View {
  let owner: String
  let userID: String
  @EnvironmentObject private var store: AppStore
  @State private var photo: ProfilePhoto?

  var body: some View {
    ProfileResource(load: { try await store.changes(owner: owner, id: userID) }) { changes in
      if changes.isEmpty {
        NoProfileHistory()
      } else {
        SocialList {
          ForEach(changes.indices, id: \.self) { index in
            let person = changes[index]
            if let change = person.change {
              ProfileChangeRow(person: person, change: change, onPhoto: { photo = $0 })
                .textSelection(.enabled)
            }
          }
        }
      }
    }
    .appPage(Text("Compare Changes"))
    .fullScreenCover(item: $photo) { PhotoViewer(photo: $0) }
  }
}

@available(iOS 26.0, *)
struct ProfileHistory: View {
  let owner: String
  @StateObject private var pager: PageLoader<NativeProfilePage>
  @State private var selected: NativeProfile?
  @State private var expanded: Int?
  @State private var photo: ProfilePhoto?

  init(owner: String, userID: String, store: AppStore) {
    self.owner = owner
    _pager = StateObject(wrappedValue: PageLoader(store: store, owner: owner) { page in
      try await store.history(owner: owner, id: userID, page: page)
    })
  }

  var body: some View {
    Group {
      if let page = pager.page {
        if page.profiles.isEmpty {
          NoProfileHistory()
        } else {
          snapshots(page)
        }
      } else if let failure = pager.failure {
        AppFailure(title: "Couldn’t Load Profile Data", detail: Text(verbatim: failure), retry: pager.retry)
      } else {
        ProgressView()
      }
    }
    .appPage(Text("Profile History"))
    .fullScreenCover(item: $photo) { PhotoViewer(photo: $0) }
    .onChange(of: pager.page?.page) { expanded = nil }
    .navigationDestination(item: $selected) { profile in
      ProfileView(owner: owner, source: .snapshot(profile))
    }
    .task(id: pager.pending) { await pager.loadPending() }
  }

  private func snapshots(_ page: NativeProfilePage) -> some View {
    SocialList {
      ForEach(page.profiles.indices, id: \.self) { index in
        let profile = page.profiles[index]
        VStack(alignment: .leading, spacing: AppStyle.captionGap) {
          HStack {
            VStack(alignment: .leading, spacing: AppStyle.lineGap) {
              if let timestamp = profile.timestampMs {
                Text(Date(timeIntervalSince1970: Double(timestamp) / 1000),
                     format: .dateTime.year().month().day().hour().minute().second())
                  .font(.footnote.weight(.medium))
              }
              if let run = profile.runId, !run.isEmpty {
                Text("Run ID: \(run)").font(.caption).foregroundStyle(AppStyle.secondary)
              }
            }
            Spacer()
            if profile.person.change != nil {
              Button {
                withAnimation { expanded = expanded == index ? nil : index }
              } label: {
                Image(systemName: expanded == index ? "chevron.up" : "chevron.down")
                  .frame(width: AppStyle.control, height: AppStyle.control)
                  .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .accessibilityLabel(expanded == index ? "Hide Changes" : "Show Changes")
            }
          }
          Button { selected = profile } label: {
            SocialUserRow(person: profile.person, query: "")
          }
          .buttonStyle(.plain)
          if expanded == index, let change = profile.person.change {
            ProfileEdits(change: change, onPhoto: { photo = $0 })
              .textSelection(.enabled)
          }
        }
      }
    }
    .id(page.page)
    .safeAreaBar(edge: .bottom, spacing: 0) {
      AppPageControls(
        page: page.page, pages: page.pageCount, total: Text("\(page.totalCount) snapshots"),
        busy: pager.pending != nil, go: pager.go, failure: pager.failure, retry: pager.retry
      )
    }
  }
}

@available(iOS 26.0, *)
private struct NoProfileHistory: View {
  var body: some View {
    AppEmptyState(
      symbol: "clock.arrow.circlepath", title: "No Profile History",
      detail: "No earlier profile changes were found for this account."
    )
  }
}
