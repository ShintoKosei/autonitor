import SwiftUI

/// Shared layout and type roles. See ios/SwiftUI.md before adding a new role.
/// Navigation bars, section text, switches and pickers use their system styles.
enum AppStyle {
  static let canvas = Color(uiColor: .systemGroupedBackground)
  static let profileCanvas = Color(uiColor: .systemBackground)
  static let secondary = Color.secondary
  static let failure = Color(uiColor: .systemRed)
  static let rowTitle = Font.body
  static let identity = Font.headline
  static let detail = Font.subheadline
  static let stateTitle = Font.title3.weight(.semibold)
  static let stateDetail = Font.callout

  static let rowHeight: CGFloat = 53
  static let identityHeight: CGFloat = 64
  static let avatar: CGFloat = 40
  static let glyph: CGFloat = 44
  static let control: CGFloat = 44
  static let sectionGap: CGFloat = 24
  static let edge: CGFloat = 16
  static let related: CGFloat = 12
  static let captionGap: CGFloat = 6
  static let lineGap: CGFloat = 2
}

/// One navigation container per tab or modal. Child destinations use appPage
/// without creating another navigation stack.
@available(iOS 26.0, *)
struct AppScreen<Content: View>: View {
  let title: LocalizedStringKey
  @ViewBuilder let content: () -> Content

  var body: some View {
    NavigationStack { content().appPage(Text(title)) }
  }
}

@available(iOS 26.0, *)
extension View {
  func appPage(_ title: Text) -> some View {
    frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(AppStyle.canvas.ignoresSafeArea())
      .navigationTitle(title)
      .navigationBarTitleDisplayMode(.inline)
  }
}

@available(iOS 26.0, *)
private struct GroupedContent: ViewModifier {
  func body(content: Content) -> some View {
    content
      .scrollContentBackground(.hidden)
      .contentMargins(.top, AppStyle.edge, for: .scrollContent)
      .listSectionSpacing(AppStyle.sectionGap)
      .environment(\.defaultMinListRowHeight, AppStyle.rowHeight)
  }
}

@available(iOS 26.0, *)
struct AppList<Rows: View>: View {
  @ViewBuilder let rows: () -> Rows

  var body: some View {
    List { rows() }.listStyle(.insetGrouped).modifier(GroupedContent())
  }
}

@available(iOS 26.0, *)
struct AppForm<Rows: View>: View {
  @ViewBuilder let rows: () -> Rows

  var body: some View {
    Form { rows() }.formStyle(.grouped).modifier(GroupedContent())
  }
}

/// Anchor the symbol from the top, independent of the number of lines and
/// whether there's an action. The whole message can scroll at accessibility sizes.
@available(iOS 26.0, *)
struct AppEmptyState: View {
  let symbol: String
  let title: LocalizedStringKey
  let detail: LocalizedStringKey
  var action: (title: LocalizedStringKey, perform: () -> Void)? = nil

  @ScaledMetric(relativeTo: .largeTitle) private var glyph = AppStyle.glyph
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    GeometryReader { geometry in
      ScrollView {
        VStack(spacing: 0) {
          Image(systemName: symbol)
            .font(.system(size: glyph, weight: .regular))
            .foregroundStyle(AppStyle.secondary)
            .frame(height: glyph)
            .accessibilityHidden(true)
          Text(title)
            .font(AppStyle.stateTitle)
            .foregroundStyle(.primary)
            .padding(.top, AppStyle.edge)
          Text(detail)
            .font(AppStyle.stateDetail)
            .foregroundStyle(AppStyle.secondary)
            .padding(.top, AppStyle.captionGap)
          if let action {
            Button(action.title, action: action.perform)
              .font(AppStyle.rowTitle)
              .buttonStyle(.borderless)
              .frame(minHeight: AppStyle.control)
              .padding(.top, AppStyle.captionGap)
          }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, AppStyle.sectionGap)
        .padding(.top, topInset(in: geometry.frame(in: .global)))
        .padding(.bottom, AppStyle.edge)
      }
      .scrollBounceBehavior(.basedOnSize)
    }
  }

  private func topInset(in content: CGRect) -> CGFloat {
    // A native search field changes the content origin. Use the same window
    // midpoint above the tab bar for all siblings, even when the field folds.
    if typeSize.isAccessibilitySize { return AppStyle.sectionGap }
    return max(AppStyle.edge, content.maxY / 2 - content.minY - glyph)
  }
}

@available(iOS 26.0, *)
struct PersonRow: View {
  enum Accessory { case none, selected, loading }
  let person: NativePerson
  var accessory: Accessory = .none
  @ScaledMetric(relativeTo: .body) private var diameter = AppStyle.avatar

  var body: some View {
    HStack(spacing: AppStyle.related) {
      Avatar(path: person.avatarPath, diameter: diameter)
      VStack(alignment: .leading, spacing: AppStyle.lineGap) {
        Text(verbatim: person.name.isEmpty ? person.id : person.name)
          .font(AppStyle.identity)
        if !person.handle.isEmpty {
          Text(verbatim: "@\(person.handle)")
            .font(AppStyle.detail).foregroundStyle(AppStyle.secondary)
        }
      }
      .lineLimit(1)
      Spacer(minLength: 0)
      switch accessory {
      case .none: EmptyView()
      case .selected:
        Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityHidden(true)
      case .loading: ProgressView()
      }
    }
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
    .listRowInsets(.vertical, (AppStyle.identityHeight - AppStyle.avatar) / 2)
  }
}

@available(iOS 26.0, *)
struct Avatar: View {
  let path: String?
  let diameter: CGFloat
  var body: some View {
    ProfileImage(photo: ProfilePhoto(path: path, url: nil, isAvatar: true))
      .frame(width: diameter, height: diameter)
      .clipShape(Circle())
      .accessibilityHidden(true)
  }
}

struct AppErrorText: View {
  let message: String
  var body: some View {
    Text(verbatim: message).font(AppStyle.detail).foregroundStyle(AppStyle.failure)
  }
}

/// Transport or startup errors can also appear inside an existing list.
@available(iOS 26.0, *)
struct AppFailure: View {
  let title: LocalizedStringKey
  var detail: Text? = nil
  var retry: (() -> Void)? = nil

  var body: some View {
    ContentUnavailableView {
      Label(title, systemImage: "exclamationmark.triangle")
    } description: {
      detail
    } actions: {
      if let retry { Button("Retry", action: retry) }
    }
  }
}

/// A nonblocking hint above content that remains usable.
struct AppNotice: View {
  let message: LocalizedStringKey

  var body: some View {
    Text(message)
      .font(AppStyle.detail)
      .foregroundStyle(.primary)
      .multilineTextAlignment(.center)
      .frame(maxWidth: .infinity)
      .padding(.horizontal, AppStyle.edge)
      .padding(.vertical, AppStyle.related)
      .background(.bar)
  }
}

/// Shared controls for manually paginated lists. The system supplies the
/// number pad and editing actions. The core still validates every request.
@available(iOS 26.0, *)
struct AppPageControls: View {
  let page: Int64
  let pages: Int64
  let total: Text
  let busy: Bool
  let go: (Int64) -> Void
  let failure: String?
  let retry: () -> Void
  @State private var jumping = false
  @State private var entry = ""

  static func target(_ entry: String, pages: Int64) -> Int64? {
    guard let value = Int64(entry.trimmingCharacters(in: .whitespacesAndNewlines)),
          value > 0, value <= pages else { return nil }
    return value
  }

  var body: some View {
    VStack(spacing: AppStyle.captionGap) {
      if let failure {
        HStack {
          AppErrorText(message: failure)
          Button("Retry", action: retry)
        }
        .padding(AppStyle.related)
        .glassEffect(.regular, in: .rect(cornerRadius: AppStyle.related))
      }
      if pages == 1 {
        total
          .font(AppStyle.detail)
          .foregroundStyle(AppStyle.secondary)
          .frame(minHeight: AppStyle.control)
      } else {
        controls
      }
    }
  }

  private var controls: some View {
    HStack(spacing: AppStyle.related) {
      arrow("Previous Page", symbol: "chevron.backward", target: page - 1)
      Button {
        entry = ""
        jumping = true
      } label: {
        VStack(spacing: AppStyle.lineGap) {
          if busy {
            ProgressView().controlSize(.small)
          } else {
            HStack(spacing: AppStyle.captionGap) {
              Text(verbatim: "\(page) / \(pages)")
              Image(systemName: "chevron.down").font(.caption)
            }
            .font(AppStyle.detail.weight(.semibold))
          }
          total
            .font(.caption)
            .foregroundStyle(AppStyle.secondary)
        }
        .monospacedDigit()
        .frame(minWidth: AppStyle.control, minHeight: AppStyle.control)
        .contentShape(Rectangle())
      }
      .accessibilityHint("Jump to Page")
      arrow("Next Page", symbol: "chevron.forward", target: page + 1)
    }
    .buttonStyle(.plain)
    .disabled(busy)
    .padding(.horizontal, AppStyle.related)
    .padding(.vertical, AppStyle.captionGap)
    .glassEffect(.regular)
    .padding(.vertical, AppStyle.captionGap)
    .alert("Jump to Page", isPresented: $jumping) {
      TextField("Page", text: $entry).keyboardType(.numberPad)
      Button("Cancel", role: .cancel) {}
      Button("Go to Page") {
        if let target = Self.target(entry, pages: pages) { go(target) }
      }
      .disabled(Self.target(entry, pages: pages) == nil)
    } message: {
      Text("Enter a page from 1 to \(pages).")
    }
  }

  private func arrow(_ title: LocalizedStringKey, symbol: String, target: Int64) -> some View {
    Button { go(target) } label: {
      Image(systemName: symbol)
        .frame(width: AppStyle.control, height: AppStyle.control)
        .contentShape(Rectangle())
    }
    .accessibilityLabel(title)
    .disabled(target < 1 || target > pages)
  }
}

struct AppMoreLabel: View {
  let title: LocalizedStringKey

  var body: some View {
    Image(systemName: "ellipsis.circle")
      .frame(minWidth: AppStyle.control, minHeight: AppStyle.control)
      .contentShape(Rectangle())
      .accessibilityLabel(title)
  }
}

@available(iOS 26.0, *)
struct RunLabel: View {
  let run: NativeRun
  var symbol = "clock"

  var body: some View {
    HStack(spacing: AppStyle.related) {
      Image(systemName: symbol).foregroundStyle(.tint)
      VStack(alignment: .leading, spacing: AppStyle.lineGap) {
        Text(run.date, format: Date.FormatStyle(date: .abbreviated, time: .standard)).font(AppStyle.rowTitle)
        Text(verbatim: run.id).font(AppStyle.detail).foregroundStyle(AppStyle.secondary)
          .lineLimit(1).truncationMode(.middle)
      }
      Spacer(minLength: 0)
    }
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }
}

/// Compact monospaced text for diagnostics, identifiers and URLs.
@available(iOS 26.0, *)
extension View {
  func appTechnicalText() -> some View {
    font(.system(.footnote, design: .monospaced))
      .textSelection(.enabled)
  }

  func appLiteralInput() -> some View {
    textInputAutocapitalization(.never)
      .autocorrectionDisabled()
  }

  func appRequestAlert(_ message: Binding<String?>) -> some View {
    alert("Couldn’t Complete Request", isPresented: Binding(
      get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } }
    )) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(verbatim: message.wrappedValue ?? "")
    }
  }
}
