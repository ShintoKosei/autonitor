import SwiftUI

/// The flat profile list has a denser text hierarchy than a settings row.
enum SocialStyle {
  static let avatar: CGFloat = 48
  static let rowInset: CGFloat = 14
  static let icon: CGFloat = 18
  static let iconGap: CGFloat = 4
  static let name = Font.callout.weight(.semibold)
  static let handleSize: CGFloat = 14
  static let badge = Font.caption.weight(.medium)
  static let badgeRadius: CGFloat = 4
  static let badgeFill = Color(uiColor: .tertiarySystemFill)
  static let verified = Color(uiColor: .systemBlue)

  static func icon(_ image: Image, size: CGFloat) -> some View {
    image
      .renderingMode(.template)
      .resizable()
      .scaledToFit()
      .frame(width: size, height: size)
      .layoutPriority(1)
  }

  @ViewBuilder static func marks(for person: NativePerson, size: CGFloat) -> some View {
    if person.isVerified {
      icon(Image("SocialVerified"), size: size)
        .foregroundStyle(SocialStyle.verified)
        .accessibilityLabel("Verified")
    }
    if person.isProtected {
      icon(Image("SocialProtected"), size: size)
        .accessibilityLabel("Protected")
    }
  }

  @ViewBuilder static func relationship(_ relation: RelationBadge) -> some View {
    if let title = badgeTitle(relation) {
      Text(title)
        .font(SocialStyle.badge)
        .padding(.horizontal, AppStyle.captionGap)
        .padding(.vertical, AppStyle.lineGap)
        .background(SocialStyle.badgeFill, in: RoundedRectangle(cornerRadius: SocialStyle.badgeRadius))
    }
  }

  private static func badgeTitle(_ relation: RelationBadge) -> LocalizedStringKey? {
    switch relation {
    case .none: nil
    case .following: "Following"
    case .followsYou: "Follows You"
    case .mutual: "Mutual"
    case .youFollowed: "You Followed"
    case .newMutual: "New Mutual"
    }
  }
}

@available(iOS 26.0, *)
struct SocialList<Rows: View>: View {
  @ViewBuilder let rows: () -> Rows

  var body: some View {
    List {
      rows()
        .listRowInsets(.horizontal, AppStyle.edge)
        .listRowInsets(.vertical, SocialStyle.rowInset)
        .listRowSeparator(.visible, edges: .bottom)
    }
    .listStyle(.plain)
    .background(AppStyle.profileCanvas.ignoresSafeArea())
    .scrollEdgeEffectStyle(.hard, for: .bottom)
  }
}

@available(iOS 26.0, *)
struct SocialUserRow: View {
  let person: NativePerson
  let query: String

  @ScaledMetric(relativeTo: .callout) private var iconSize = SocialStyle.icon
  @ScaledMetric(relativeTo: .subheadline) private var handleSize = SocialStyle.handleSize
  @Environment(\.dynamicTypeSize) private var typeSize

  init(person: NativePerson, query: String) {
    self.person = person
    self.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  var body: some View {
    HStack(alignment: .top, spacing: AppStyle.related) {
      Avatar(path: person.avatarPath, diameter: SocialStyle.avatar)
      VStack(alignment: .leading, spacing: AppStyle.lineGap) {
        name
        identity
        if person.isAutomated || person.parodyLabel != nil {
          fittingLine { annotations }
            .font(.footnote)
            .foregroundStyle(AppStyle.secondary)
        }
        if let bio = person.bio {
          let text = bio.split(whereSeparator: \.isWhitespace).joined(separator: " ")
          if !text.isEmpty {
            highlighted(excerpt(text))
              .font(AppStyle.detail)
              .foregroundStyle(.primary)
              .lineLimit(2)
              .padding(.top, AppStyle.lineGap)
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .multilineTextAlignment(.leading)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }

  private var name: some View {
    HStack(spacing: SocialStyle.iconGap) {
      highlighted(person.name.isEmpty ? person.id : person.name)
        .font(SocialStyle.name)
        .lineLimit(1)
      SocialStyle.marks(for: person, size: iconSize)
    }
    .foregroundStyle(.primary)
  }

  private var identity: some View {
    fittingLine {
      if !person.handle.isEmpty {
        highlighted("@\(person.handle)")
          .font(.system(size: handleSize))
          .lineLimit(1)
      }
      SocialStyle.relationship(person.badge)
    }
    .foregroundStyle(AppStyle.secondary)
  }

  @ViewBuilder private var annotations: some View {
    if person.isAutomated {
      HStack(spacing: SocialStyle.iconGap) {
        SocialStyle.icon(Image("SocialBot"), size: iconSize).accessibilityHidden(true)
        Text("Automated")
      }
    }
    if let parody = person.parodyLabel { Text(verbatim: parody) }
  }

  // Measure both labels at their ideal widths before allowing either to wrap.
  private func fittingLine<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: AppStyle.captionGap, content: content)
        .fixedSize(horizontal: true, vertical: false)
      VStack(alignment: .leading, spacing: AppStyle.lineGap, content: content)
    }
  }

  private func excerpt(_ text: String) -> String {
    guard !query.isEmpty, let match = text.range(of: query, options: .caseInsensitive)
    else { return text }
    let context = text[..<match.lowerBound].suffix(typeSize.isAccessibilitySize ? 2 : 8)
    guard context.startIndex != text.startIndex else { return text }
    return "…" + String(text[context.startIndex...])
  }

  private func highlighted(_ text: String) -> Text {
    guard !query.isEmpty else { return Text(verbatim: text) }
    // Search the original slice. Case conversion can change Unicode lengths.
    var remaining = text[...]
    var result = AttributedString()
    while let match = remaining.range(of: query, options: .caseInsensitive), !match.isEmpty {
      result.append(AttributedString(String(remaining[..<match.lowerBound])))
      var hit = AttributedString(String(remaining[match]))
      hit.foregroundColor = .accentColor
      hit.inlinePresentationIntent = .stronglyEmphasized
      result.append(hit)
      remaining = remaining[match.upperBound...]
    }
    result.append(AttributedString(String(remaining)))
    return Text(result)
  }
}
