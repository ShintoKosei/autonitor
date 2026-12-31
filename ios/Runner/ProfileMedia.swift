import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Only user-initiated navigation may leave the app. No profile image request
/// runs when scrolling a list or opening a locally saved snapshot.
enum ProfileLinks {
  static func web(_ raw: String?) -> URL? {
    guard let raw, let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
          let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
          url.host?.isEmpty == false, url.user == nil, url.password == nil else { return nil }
    return url
  }

  static func profile(_ handle: String, app: Bool = false) -> URL? {
    guard handle.range(of: #"^[a-zA-Z0-9_]{1,15}$"#, options: .regularExpression) != nil else { return nil }
    return URL(string: app ? "twitter://user?screen_name=\(handle)" : "https://x.com/\(handle)")
  }

  static func byID(_ id: String) -> URL? {
    guard !id.isEmpty, id.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
    return URL(string: "https://x.com/intent/user?user_id=\(id)")
  }
}

struct ProfilePhoto: Identifiable, Hashable {
  let path: String?
  let url: String?
  let isAvatar: Bool
  var id: Self { self }

  var remote: URL? {
    guard let link = ProfileLinks.web(url), link.scheme == "https",
          ["pbs.twimg.com", "abs.twimg.com"].contains(link.host?.lowercased() ?? ""), link.port == nil else { return nil }
    return link
  }

  func read() async -> UIImage? {
    guard let path else { return nil }
    return await Task.detached(priority: .utility) {
      UIImage(contentsOfFile: path)?.preparingForDisplay()
    }.value
  }

  /// A restored filename may expose account IDs or have a misleading suffix.
  /// Use a generic name and identify the format from the original bytes.
  func prepareExport() throws -> ProfilePhotoExport {
    let fm = FileManager.default
    let support = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                             appropriateFor: nil, create: false)
    let media = support.resolvingSymlinksInPath().appendingPathComponent("media_history")
    guard let path, path.hasPrefix("/"), !path.utf8.contains(0) else {
      throw CocoaError(.fileReadInvalidFileName)
    }
    let file = URL(fileURLWithPath: path)
    let source = file.resolvingSymlinksInPath()
    guard source.path.hasPrefix(media.path + "/"),
          try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
          try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
      throw CocoaError(.fileReadNoPermission)
    }
    let data = try Data(contentsOf: source)
    guard let image = CGImageSourceCreateWithData(data as CFData, nil),
          CGImageSourceGetCount(image) > 0,
          let identifier = CGImageSourceGetType(image),
          let type = UTType(identifier as String), type.conforms(to: .image),
          let suffix = type.preferredFilenameExtension else {
      throw CocoaError(.fileReadCorruptFile)
    }
    let name = isAvatar ? "avatar" : "banner"
    return try ProfilePhotoExport(data: data, name: "\(name).\(suffix)")
  }
}

/// The picker owns a temporary copy, never the live file. Also clean up if
/// the viewer goes away while the file is being prepared.
final class ProfilePhotoExport: Identifiable, Sendable {
  let file: PreparedExport
  private let directory: URL

  fileprivate init(data: Data, name: String) throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: dir, withIntermediateDirectories: false)
    directory = dir
    file = PreparedExport(url: dir.appendingPathComponent(name))
    do {
      try data.write(to: file.url, options: [.withoutOverwriting, .completeFileProtection])
    } catch {
      discard()
      throw error
    }
  }

  func discard() { try? FileManager.default.removeItem(at: directory) }
  deinit { discard() }
}

@available(iOS 26.0, *)
struct ProfileImage: View {
  let photo: ProfilePhoto
  @State private var image: UIImage?

  var body: some View {
    Group {
      if let image {
        Image(uiImage: image).resizable().scaledToFill()
      } else if photo.isAvatar {
        Image(systemName: "person.crop.circle.fill")
          .resizable().scaledToFit().foregroundStyle(AppStyle.secondary)
      } else {
        Color(uiColor: .tertiarySystemFill)
      }
    }
    .task(id: photo.path) {
      image = nil
      let loaded = await photo.read()
      if !Task.isCancelled { image = loaded }
    }
  }
}

@available(iOS 26.0, *)
struct PhotoViewer: View {
  let photo: ProfilePhoto
  @Environment(\.dismiss) private var dismiss
  @State private var image: UIImage?
  @State private var loading = true
  @State private var preparing = false
  @State private var export: ProfilePhotoExport?
  @State private var exportFailed = false

  var body: some View {
    AppScreen(title: photo.isAvatar ? "Profile Picture" : "Profile Banner") {
      Group {
        if let image {
          ZoomPhoto(image: image) { dismiss() }
        } else if loading {
          ProgressView()
        } else {
          AppEmptyState(
            symbol: "photo", title: "Image Not Saved",
            detail: "This image isn’t available on this device."
          )
        }
      }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close", role: .close) { dismiss() }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
          if let url = photo.remote {
            Link(destination: url) { Label("Open in Browser", systemImage: "safari") }
          }
          if let image {
            if preparing {
              ProgressView()
            } else {
              Button("Save to Files", systemImage: "folder.badge.plus") { preparing = true }
                .disabled(export != nil)
            }
            let item = Image(uiImage: image)
            ShareLink(item: item, preview: SharePreview("Photo", image: item))
          }
        }
      }
      .task {
        image = await photo.read()
        loading = false
      }
      .task(id: preparing) {
        guard preparing else { return }
        defer { preparing = false }
        do {
          let copy = try await Task.detached(priority: .userInitiated) { [photo] in
            try photo.prepareExport()
          }.value
          if !Task.isCancelled { export = copy }
        } catch {
          if !Task.isCancelled { exportFailed = true }
        }
      }
      .sheet(item: $export) { copy in
        SettingsFileExporter(file: copy.file) { _ in export = nil }
          .onDisappear { copy.discard() }
      }
      .alert("Couldn’t save the image.", isPresented: $exportFailed) {
        Button("OK", role: .cancel) {}
      }
    }
    .preferredColorScheme(.dark)
  }
}

private struct ZoomPhoto: UIViewRepresentable {
  let image: UIImage
  let dismiss: () -> Void

  final class Canvas: UIScrollView, UIScrollViewDelegate {
    let photo = UIImageView()
    let swipe = UISwipeGestureRecognizer()
    var dismiss: () -> Void

    init(_ image: UIImage, dismiss: @escaping () -> Void) {
      self.dismiss = dismiss
      super.init(frame: .zero)
      photo.image = image
      photo.contentMode = .scaleAspectFit
      addSubview(photo)
      delegate = self
      maximumZoomScale = 5
      showsHorizontalScrollIndicator = false
      showsVerticalScrollIndicator = false
      contentInsetAdjustmentBehavior = .never
      swipe.direction = .down
      swipe.addTarget(self, action: #selector(swipedDown))
      addGestureRecognizer(swipe)
      panGestureRecognizer.require(toFail: swipe)
    }
    required init?(coder: NSCoder) { nil }
    @objc private func swipedDown() {
      guard zoomScale == minimumZoomScale, !isZooming, !isZoomBouncing else { return }
      dismiss()
    }
    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
      swipe.isEnabled = false
    }
    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
      swipe.isEnabled = scale == minimumZoomScale
    }
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { photo }
    override func layoutSubviews() {
      super.layoutSubviews()
      if bounds.size != photo.bounds.size {
        zoomScale = 1
        swipe.isEnabled = true
        photo.frame = CGRect(origin: .zero, size: bounds.size)
        contentSize = bounds.size
      }
    }
  }

  func makeUIView(context: Context) -> Canvas { Canvas(image, dismiss: dismiss) }
  func updateUIView(_ uiView: Canvas, context: Context) { uiView.dismiss = dismiss }
}
