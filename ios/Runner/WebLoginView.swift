import Combine
import OSLog
import SwiftUI
import WebKit

@available(iOS 26.0, *)
struct WebLoginView: View {
  let requiredCookies: [String]
  let onConfirm: (String) -> Void
  @StateObject private var browser = LoginBrowser()
  @State private var checking = false
  @State private var pendingHeader: String?
  @State private var incomplete = false

  var body: some View {
    LoginWebView(webView: browser.webView)
      .opacity(browser.failed ? 0 : 1)
      .accessibilityHidden(browser.failed)
      .allowsHitTesting(!checking && !browser.failed)
      .overlay {
        if browser.failed {
          AppFailure(
            title: "Couldn’t Load Page",
            detail: Text("If you signed in to X, tap Done to check your session."),
            retry: browser.reload
          )
        }
      }
      .safeAreaInset(edge: .top, spacing: 0) {
        if browser.redirectInterrupted {
          AppNotice(message: "If you signed in to X, tap Done to check your session.")
        }
      }
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          if checking {
            ProgressView()
          } else {
            Button("Done", action: checkSession)
          }
        }
        ToolbarItemGroup(placement: .bottomBar) {
          Button("Back", systemImage: "chevron.backward") { browser.webView.goBack() }
            .disabled(checking || !browser.canGoBack)
          Button("Forward", systemImage: "chevron.forward") { browser.webView.goForward() }
            .disabled(checking || !browser.canGoForward)
          Spacer()
          Text(verbatim: browser.host)
            .lineLimit(1)
            .truncationMode(.head)
          Spacer()
          Button("Reload", systemImage: "arrow.clockwise") { browser.reload() }
            .disabled(checking)
        }
      }
      .alert("Use This X Session?", isPresented: .init(
        get: { pendingHeader != nil }, set: { if !$0 { pendingHeader = nil } }
      ), presenting: pendingHeader) { header in
        Button("Cancel", role: .cancel) {}
        Button("Add Account") { onConfirm(header) }
      } message: { _ in
        Text("Use the cookies from x.com to add or update this account?")
      }
      .alert("Sign-In Incomplete", isPresented: $incomplete) {
        Button("OK", role: .cancel) {}
      } message: {
        Text("Sign in to X first. If you just signed in, wait a moment and tap Done again.")
      }
      .onDisappear {
        checking = false
        pendingHeader = nil
        browser.webView.stopLoading()
      }
  }

  // Only an explicit tap reads this sheet's private store. A redirect can
  // fail after sign-in, before the destination URL is ever committed.
  private func checkSession() {
    guard !checking else { return }
    checking = true
    Task {
      defer { checking = false }
      do {
        let header = try await browser.sessionHeader(required: requiredCookies)
        if checking { pendingHeader = header }
      } catch {
        if checking { incomplete = true }
      }
    }
  }
}

@available(iOS 26.0, *)
private struct LoginWebView: UIViewRepresentable {
  let webView: WKWebView

  func makeUIView(context: Context) -> WKWebView { webView }
  func updateUIView(_ uiView: WKWebView, context: Context) {}
}

@available(iOS 26.0, *)
@MainActor
final class LoginBrowser: NSObject, ObservableObject, WKNavigationDelegate {
  let webView: WKWebView
  @Published private(set) var canGoBack = false
  @Published private(set) var canGoForward = false
  @Published private(set) var host = ""
  private enum NavigationIssue { case interrupted, failed }
  @Published private var issue: NavigationIssue?
  var failed: Bool { issue == .failed }
  var redirectInterrupted: Bool { issue == .interrupted }

  private static let log = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "Autonitor", category: "WebLogin"
  )
  private let startURL: URL?

  init(startURL: URL? = URL(string: "https://x.com/login")) {
    self.startURL = startURL
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    webView = WKWebView(frame: .zero, configuration: configuration)
    super.init()
    webView.navigationDelegate = self
    webView.allowsBackForwardNavigationGestures = true
    // WebKit updates these properties for pushState and interactive gestures too.
    webView.publisher(for: \.canGoBack).assign(to: &$canGoBack)
    webView.publisher(for: \.canGoForward).assign(to: &$canGoForward)
    webView.publisher(for: \.url).map { $0?.host?.lowercased() ?? "" }.assign(to: &$host)
    reload()
  }

  func reload() {
    issue = nil
    if let startURL, webView.url == nil || webView.reload() == nil {
      webView.load(URLRequest(url: startURL))
    }
  }

  func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
    issue = nil
  }

  func webView(
    _ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
    decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void
  ) {
    if navigationResponse.isForMainFrame,
       let response = navigationResponse.response as? HTTPURLResponse,
       response.statusCode >= 400 {
      Self.log.notice("Main document HTTP status: \(response.statusCode, privacy: .public)")
      issue = .failed
      decisionHandler(.cancel)
      return
    }
    decisionHandler(.allow)
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    handleNavigationError(error)
  }

  func webView(
    _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
    withError error: Error
  ) {
    handleNavigationError(error)
  }

  private func handleNavigationError(_ error: Error) {
    let error = error as NSError
    if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled { return }
    // 102 means WebKit interrupted a navigation due to a policy change.
    // Keep the last committed page usable. Never log URLs, headers or cookies.
    if (error.domain == "WebKitErrorDomain" || error.domain == WKErrorDomain)
        && error.code == 102 {
      if issue != .failed { issue = .interrupted }
      Self.log.notice("Navigation interrupted by WebKit policy")
      return
    }
    Self.log.notice("Main document navigation failed: \(error.code, privacy: .public)")
    issue = .failed
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    issue = .failed
  }

  func sessionHeader(required: [String]) async throws -> String {
    let store = webView.configuration.websiteDataStore.httpCookieStore
    return try LoginCookies.browserHeader(await store.allCookies(), required: required)
  }
}

// Match lib/utils/login_cookies.dart. Keep insertion order, including when a
// more specific cookie replaces a previous value, and never decode its value.
@available(iOS 26.0, *)
private enum LoginCookies {
  private enum ValidationError: Error { case invalid }

  static func browserHeader(_ cookies: [HTTPCookie], required: [String]) throws -> String {
    var names: [String] = []
    var selected: [String: HTTPCookie] = [:]
    let now = Date()
    for cookie in cookies {
      let domain = cookie.domain.lowercased()
      guard domain == "x.com" || domain == ".x.com" else { continue }
      if let expiry = cookie.expiresDate, expiry <= now { continue }
      if let previous = selected[cookie.name] {
        guard specificity(cookie) > specificity(previous) else { continue }
      } else {
        names.append(cookie.name)
      }
      selected[cookie.name] = cookie
    }
    // The shared core supplies the field names and validates the actual account
    // after confirmation. A visitor cookie alone is never a completed sign-in.
    guard !required.isEmpty, required.allSatisfy({ selected[$0]?.value.isEmpty == false }) else {
      throw ValidationError.invalid
    }
    let pairs = names.compactMap { selected[$0] }.map { ($0.name, $0.value) }
    return pairs.map { name, value in "\(name)=\(value)" }.joined(separator: "; ")
  }

  private static func specificity(_ cookie: HTTPCookie) -> Int {
    let hostOnly = !cookie.domain.hasPrefix(".")
    let length = cookie.domain.utf16.count - (hostOnly ? 0 : 1)
    return length * 100_000 + (hostOnly ? 10_000 : 0) + min(cookie.path.utf16.count, 9_999)
  }
}
