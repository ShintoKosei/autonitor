import SwiftUI

/// Shared by the live profile and historical snapshots. The parent owns
/// scrolling, navigation, media presentation and the selected chart.
@available(iOS 26.0, *)
struct ProfileContent<VisitActions: View>: View {
  let profile: NativeProfile
  let isOwner: Bool
  let onMetric: (ProfileMetric) -> Void
  let onPhoto: (ProfilePhoto) -> Void
  let onHistory: (() -> Void)?
  let onFormerHandles: () -> Void
  @ViewBuilder let visitActions: (String) -> VisitActions
  @State private var mention: String?
  @State private var showingExperience = true

  @Environment(\.locale) private var locale
  @ScaledMetric(relativeTo: .title2) private var markSize: CGFloat = 23
  @ScaledMetric(relativeTo: .footnote) private var botSize = SocialStyle.icon

  private var person: NativePerson { profile.person }
  @State private var copiedID: String?
  private let portrait: CGFloat = 78
  private let ring: CGFloat = 3

  var body: some View {
    VStack(alignment: .leading, spacing: AppStyle.captionGap) {
      header
      VStack(alignment: .leading, spacing: AppStyle.related) {
        identity
        if let bio = nonempty(person.bio) {
          ProfileBio(text: bio) { mention = $0 }
            .confirmationDialog("Visit Profile", isPresented: Binding(
              get: { mention != nil }, set: { if !$0 { mention = nil } }
            ), presenting: mention, actions: visitActions)
        }
        if let first = profile.jobs.first { experience(first) }
        metadata
        status
        statistics
        Divider()
        identifiers
        snapshot
      }
      .padding(.horizontal, AppStyle.edge)
      .padding(.bottom, AppStyle.sectionGap)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(AppStyle.profileCanvas)
  }

  private var header: some View {
    let banner = ProfilePhoto(path: profile.bannerPath, url: profile.bannerUrl, isAvatar: false)
    let avatar = ProfilePhoto(path: person.avatarPath, url: profile.avatarUrl, isAvatar: true)
    return VStack(spacing: 0) {
      Button { onPhoto(banner) } label: {
        Color(uiColor: .systemFill)
          .aspectRatio(3, contentMode: .fit)
          .frame(maxWidth: .infinity, minHeight: 110, maxHeight: 220)
          .overlay {
            GeometryReader { bounds in
              ProfileImage(photo: banner)
                .frame(width: bounds.size.width, height: bounds.size.height)
                .clipped()
            }
          }
          .contentShape(Rectangle())
      }
      .accessibilityLabel("Profile Banner")
      .buttonStyle(.plain)
      .disabled(!hasImage(banner))

      HStack(alignment: .top, spacing: AppStyle.captionGap) {
        Button { onPhoto(avatar) } label: {
          ProfileImage(photo: avatar)
            .frame(width: portrait, height: portrait)
            .clipShape(Circle())
            .padding(ring)
            .background(AppStyle.profileCanvas, in: Circle())
            .contentShape(Circle())
        }
        .accessibilityLabel("Profile Picture")
        .buttonStyle(.plain)
        .disabled(!hasImage(avatar))
        .padding(.top, -(portrait / 2 + ring))

        Spacer(minLength: 0)
        HStack(spacing: AppStyle.captionGap) {
          if let onHistory {
            Button("Profile History", systemImage: "clock.arrow.circlepath", action: onHistory)
          }
          Menu("View on X", systemImage: "arrow.up.right.square") {
            visitActions(person.handle)
          }
          .menuIndicator(.hidden)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .controlSize(.large)
        .padding(.top, AppStyle.captionGap)
      }
      .padding(.horizontal, AppStyle.edge)
    }
  }

  private func hasImage(_ photo: ProfilePhoto) -> Bool {
    nonempty(photo.path) != nil || photo.remote != nil
  }

  private var identity: some View {
    VStack(alignment: .leading, spacing: AppStyle.lineGap) {
      HStack(alignment: .top, spacing: SocialStyle.iconGap) {
        Text(verbatim: person.name.isEmpty ? person.id : person.name)
          .font(.title2.bold())
          .textSelection(.enabled)
        SocialStyle.marks(for: person, size: markSize)
      }
      .foregroundStyle(.primary)
      .accessibilityAddTraits(.isHeader)
      ProfileFlow(spacing: AppStyle.captionGap) {
        if !person.handle.isEmpty {
          Menu { visitActions(person.handle) } label: { Text(verbatim: "@\(person.handle)") }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
        }
        SocialStyle.relationship(person.badge)
      }
      .font(AppStyle.stateDetail)
      .foregroundStyle(AppStyle.secondary)
      if person.isAutomated || nonempty(profile.automatedBy) != nil {
        HStack(spacing: SocialStyle.iconGap) {
          SocialStyle.icon(Image("SocialBot"), size: botSize).accessibilityHidden(true)
          if let handle = nonempty(profile.automatedBy) {
            let username = "@\(handle)"
            Menu("Automated by \(username)") { visitActions(handle) }
              .menuIndicator(.hidden)
              .foregroundStyle(.tint)
          } else {
            Text("Automated")
          }
        }
        .font(.footnote)
        .foregroundStyle(AppStyle.secondary)
      }
      if let parody = nonempty(person.parodyLabel) {
        Label { Text(verbatim: parody) } icon: { Image(systemName: "theatermasks") }
          .font(.footnote)
          .foregroundStyle(AppStyle.secondary)
      }
    }
  }

  private var metadata: some View {
    ProfileFlow(spacing: AppStyle.edge) {
      if let latest = profile.formerHandles.first {
        let extra = profile.formerHandles.count - 1
        if extra > 0 {
          Button(action: onFormerHandles) {
            formerLabel(latest, extra: extra)
          }
          .buttonStyle(.plain)
        } else {
          Menu {
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = "@\(latest)" }
            visitActions(latest)
          } label: { formerLabel(latest, extra: 0) }
          .menuIndicator(.hidden)
          .buttonStyle(.plain)
        }
      }
      if let profession = nonempty(profile.profession) {
        detail("briefcase", profession)
      }
      if let location = nonempty(profile.location) {
        detail("mappin.and.ellipse", location)
      }
      if let link = nonempty(profile.link), let url = ProfileLinks.web(link) {
        Link(destination: url) {
          Label { Text(verbatim: link) } icon: { Image(systemName: "link") }
            .foregroundStyle(.tint)
        }
      }
      if let birthday = nonempty(profile.birthday) {
        let value = formattedBirthday(birthday)
        detail("birthday.cake", value)
          .accessibilityLabel("Birthday")
          .accessibilityValue(Text(verbatim: value))
      }
      if let joined = nonempty(profile.joined) {
        Label("Joined \(formattedJoin(joined))", systemImage: "calendar")
      }
      if !isOwner {
        HStack(spacing: AppStyle.captionGap) {
          capability("Direct Messages", symbol: "envelope", available: profile.canDm)
          capability("Photo Tagging", symbol: "tag", available: profile.canMediaTag)
        }
      }
    }
    .font(AppStyle.detail)
    .foregroundStyle(AppStyle.secondary)
  }

  private func formerLabel(_ handle: String, extra: Int) -> some View {
    ProfileFlow(spacing: AppStyle.captionGap) {
      Label("Former Usernames", systemImage: "clock.arrow.circlepath")
      Text(verbatim: "@\(handle)").foregroundStyle(.tint)
      if extra > 0 { Text(verbatim: "+\(extra)").foregroundStyle(.tint) }
    }
    .frame(minHeight: AppStyle.control)
    .contentShape(Rectangle())
  }

  private func detail(_ symbol: String, _ value: String) -> some View {
    Label { Text(verbatim: value).textSelection(.enabled) } icon: { Image(systemName: symbol) }
  }

  private func capability(_ label: LocalizedStringKey, symbol: String, available: Bool) -> some View {
    Image(systemName: symbol)
      .symbolVariant(available ? .none : .slash)
      .foregroundStyle(available ? Color.accentColor : AppStyle.secondary)
      .accessibilityLabel(label)
      .accessibilityValue(available ? Text("Yes") : Text("No"))
  }

  @ViewBuilder private var status: some View {
    Group {
      switch profile.status {
      case "suspended": Label("Suspended", systemImage: "lock")
      case "deactivated": Label("Deactivated", systemImage: "person.crop.circle.badge.xmark")
      case "temporarily_restricted", "restricted":
        Label("Restricted", systemImage: "exclamationmark.triangle")
      default: EmptyView()
      }
    }
    .font(AppStyle.identity)
    .foregroundStyle(AppStyle.failure)
  }

  private func experience(_ first: NativeJob) -> some View {
    DisclosureGroup(isExpanded: $showingExperience) {
      VStack(alignment: .leading, spacing: AppStyle.related) {
        ForEach(profile.jobs.indices, id: \.self) { index in
          let job = profile.jobs[index]
          let employer = joined([job.company, job.kind])
          let dates = joined([job.start, job.end], separator: " – ")
          let period = joined([dates, job.duration])
          VStack(alignment: .leading, spacing: AppStyle.lineGap) {
            if !job.title.isEmpty { Text(verbatim: job.title).font(SocialStyle.name) }
            if !employer.isEmpty { Text(verbatim: employer) }
            if !period.isEmpty { Text(verbatim: period).foregroundStyle(AppStyle.secondary) }
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.vertical, AppStyle.captionGap)
    } label: {
      let summary = joined([first.company, first.title])
      Label {
        if showingExperience || summary.isEmpty { Text("Work Experience") }
        else { Text(verbatim: summary) }
      } icon: { Image(systemName: "briefcase") }
    }
    .font(AppStyle.detail)
  }

  private var statistics: some View {
    VStack(alignment: .leading, spacing: 0) {
      ProfileFlow(spacing: AppStyle.edge) {
        metric(.following)
        metric(.followers)
      }
      ProfileFlow(spacing: SocialStyle.rowInset) {
        metric(.posts)
        metric(.media)
        metric(.likes)
        metric(.listed)
      }
    }
    .font(AppStyle.detail)
  }

  private func metric(_ field: ProfileMetric) -> some View {
    Button { onMetric(field) } label: {
      HStack(alignment: .firstTextBaseline, spacing: SocialStyle.iconGap) {
        Text(profile.counts[field.rawValue, default: 0], format: .number).bold()
        Text(field.label).foregroundStyle(AppStyle.secondary)
      }
      .frame(minHeight: AppStyle.control)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private var identifiers: some View {
    VStack(alignment: .leading, spacing: AppStyle.related) {
      if let id = nonempty(profile.pinnedId) {
        LabeledContent {
          if id.allSatisfy(\.isNumber), let url = ProfileLinks.web("https://x.com/i/status/\(id)") {
            Link(destination: url) { Text(verbatim: id) }
          } else {
            Text(verbatim: id).textSelection(.enabled)
          }
        } label: { Label("Pinned Post", systemImage: "pin") }
      }
      LabeledContent {
        HStack(spacing: AppStyle.captionGap) {
          Text(verbatim: person.id).textSelection(.enabled)
          Button {
            UIPasteboard.general.string = person.id
            copiedID = person.id
          } label: {
            Image(systemName: copiedID == person.id ? "checkmark" : "doc.on.doc")
              .frame(minWidth: AppStyle.control, minHeight: AppStyle.control)
              .contentShape(Rectangle())
          }
          .accessibilityLabel("Copy User ID")
        }
      } label: { Label("User ID", systemImage: "number") }
    }
    .font(AppStyle.detail)
  }

  @ViewBuilder private var snapshot: some View {
    if profile.timestampMs != nil || nonempty(profile.runId) != nil {
      VStack(spacing: AppStyle.lineGap) {
        if let time = profile.timestampMs {
          let date = Date(timeIntervalSince1970: Double(time) / 1000)
          Text(date, format: .dateTime.year().month().day().hour().minute().second())
        }
        if let run = nonempty(profile.runId) {
          Text("Run ID")
          Text(verbatim: run).textSelection(.enabled)
        }
      }
      .multilineTextAlignment(.center)
      .frame(maxWidth: .infinity)
      .font(.footnote)
      .foregroundStyle(AppStyle.secondary)
    }
  }

  private func joined(_ values: [String?], separator: String = " · ") -> String {
    values.compactMap(nonempty).joined(separator: separator)
  }

  private func nonempty(_ value: String?) -> String? {
    guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
    else { return nil }
    return text
  }

  private func formattedBirthday(_ raw: String) -> String {
    let parts = raw.split(separator: "-")
    guard parts.count == 2 || parts.count == 3,
          let day = parts.last.flatMap({ Int($0) }), let month = Int(parts[parts.count - 2]),
          let year = parts.count == 3 ? Int(parts[0]) : 2000 else { return raw }
    let calendar = Calendar(identifier: .gregorian)
    let components = DateComponents(year: year, month: month, day: day)
    guard components.isValidDate(in: calendar), let date = calendar.date(from: components)
    else { return raw }
    let style = Date.FormatStyle().locale(locale).month(.wide).day()
    return date.formatted(parts.count == 3 ? style.year() : style)
  }

  private func formattedJoin(_ raw: String) -> String {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.dateFormat = "EEE MMM d HH:mm:ss Z yyyy"
    let date = format.date(from: raw) ?? (try? Date(raw, strategy: .iso8601))
      ?? (try? Date(raw, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    return date?.formatted(.dateTime.locale(locale).year().month().day().hour().minute().second())
      ?? raw
  }
}

/// Keep a single selectable paragraph. Mentions within links and email
/// addresses belong to those entities, never to the local profile router.
@available(iOS 26.0, *)
private struct ProfileBio: View {
  let text: String
  let onMention: (String) -> Void

  private static let links = try? NSDataDetector(
    types: NSTextCheckingResult.CheckingType.link.rawValue
  )
  private static let mentions = try? NSRegularExpression(
    pattern: #"(?<![A-Za-z0-9_@])@[A-Za-z0-9_]{1,15}(?![A-Za-z0-9_])"#
  )

  var body: some View {
    Text(attributed)
      .font(AppStyle.rowTitle)
      .textSelection(.enabled)
      .environment(\.openURL, OpenURLAction { url in
        if url.scheme == "profile-mention" {
          onMention(url.lastPathComponent)
          return .handled
        }
        guard let web = ProfileLinks.web(url.absoluteString) else { return .discarded }
        return .systemAction(web)
      })
  }

  private var attributed: AttributedString {
    let result = NSMutableAttributedString(string: text)
    let range = NSRange(text.startIndex..., in: text)
    let links = Self.links?.matches(in: text, range: range) ?? []
    for match in links {
      if let url = ProfileLinks.web(match.url?.absoluteString) {
        result.addAttribute(.link, value: url, range: match.range)
      }
    }
    for match in Self.mentions?.matches(in: text, range: range) ?? [] {
      guard !links.contains(where: { NSIntersectionRange($0.range, match.range).length > 0 }),
            let indices = Range(match.range, in: text),
            let url = URL(string: "profile-mention:/\(text[indices].dropFirst())")
      else { continue }
      result.addAttribute(.link, value: url, range: match.range)
    }
    return AttributedString(result)
  }
}

/// Wrap whole profile fields or count/label pairs first. A single long field
/// still receives the full available width so its own text can break lines.
@available(iOS 26.0, *)
private struct ProfileFlow: Layout {
  let spacing: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    layout(subviews, width: proposal.width ?? .infinity).size
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    let frames = layout(subviews, width: bounds.width).frames
    for (view, frame) in zip(subviews, frames) {
      view.place(
        at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
        anchor: .topLeading, proposal: ProposedViewSize(frame.size)
      )
    }
  }

  private func layout(_ subviews: Subviews, width: CGFloat) -> (size: CGSize, frames: [CGRect]) {
    var frames = [CGRect]()
    var point = CGPoint.zero
    var size = CGSize.zero
    var rowStart = 0
    // A tappable field has a taller hit target than a plain metadata label.
    // Keep their visual centers on the same line, including after wrapping.
    func alignRow() {
      for index in rowStart..<frames.count {
        let inset = (size.height - frames[index].maxY) / 2
        frames[index].origin.y += inset
      }
      rowStart = frames.count
    }
    for view in subviews {
      var item = view.sizeThatFits(.unspecified)
      if item.width > width {
        item = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
      }
      if point.x > 0, point.x + item.width > width {
        alignRow()
        point = CGPoint(x: 0, y: size.height + AppStyle.captionGap)
      }
      let frame = CGRect(origin: point, size: item)
      frames.append(frame)
      size.width = max(size.width, frame.maxX)
      size.height = max(size.height, frame.maxY)
      point.x = frame.maxX + spacing
    }
    alignRow()
    return (size, frames)
  }
}
