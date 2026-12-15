import SwiftUI
import WebKit

extension Site {
  var storeID: UUID {
    UUID(
      uuidString: self == .red
        ? "AFD29D0C-8596-45C2-A24A-0CCF9C708A31" : "6CFACDD4-B108-46B5-9CAF-89440C1C954A")!
  }
}

// Avoid the system WebKit context actions for launching another app.
private final class PlatformWebView: WKWebView {
  override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
    super.willOpenMenu(menu, with: event)
    for item in menu.items {
      if let action = item.action,
        !["copy:", "paste:", "cut:", "selectAll:"].contains(NSStringFromSelector(action))
      {
        menu.removeItem(item)
      }
    }
  }
}

@MainActor final class PlatformPage: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate
{
  let site: Site
  let dataStore: WKWebsiteDataStore
  @Published private(set) var web: WKWebView
  @Published private(set) var host: String = ""
  @Published private(set) var loading = false
  @Published private(set) var didOpen = false
  @Published private(set) var clearing = false
  @Published var notice: String?
  @Published private(set) var pendingTerm: String?
  private var expectedSearch = false
  private var firstRequest: URL?
  private var slowSearch: Task<Void, Never>?
  private func resetSearch() {
    slowSearch?.cancel()
    slowSearch = nil
    pendingTerm = nil
    expectedSearch = false
  }
  func search(_ term: String) {
    guard let url = site.search(term), !clearing else { return }
    open(url)
    pendingTerm = term
    expectedSearch = true
    slowSearch = Task { [weak self] in
      do { try await Task.sleep(nanoseconds: 12_000_000_000) } catch { return }
      guard let self, self.expectedSearch, self.notice == nil else { return }
      self.notice = "搜索页响应较慢。可重试，或复制搜索词后在首页的搜索框中粘贴。"
    }
  }
  func retrySearch() {
    if let term = pendingTerm { search(term) }
  }
  func retryPage() {
    if let url = web.url, site.allows(url) {
      web.reload()
    } else {
      open(firstRequest ?? site.startPage)
    }
  }
  private var observations: [NSKeyValueObservation] = []

  private static func make(_ store: WKWebsiteDataStore) -> WKWebView {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = store
    config.mediaTypesRequiringUserActionForPlayback = .all
    let view = PlatformWebView(frame: .zero, configuration: config)
    view.allowsBackForwardNavigationGestures = true
    view.allowsLinkPreview = false
    return view
  }
  init(_ site: Site, persistent: Bool = true) {
    self.site = site
    dataStore = persistent ? WKWebsiteDataStore(forIdentifier: site.storeID) : .nonPersistent()
    web = Self.make(dataStore)
    super.init()
    configure()
  }
  private func configure() {
    web.navigationDelegate = self
    web.uiDelegate = self
    observations = [
      web.observe(\.url, options: .new) { [weak self] _, _ in
        Task { @MainActor in self?.host = self?.web.url?.host ?? "" }
      }
    ]
  }
  func open(_ url: URL) {
    guard !clearing, site.allows(url) else { return }
    notice = nil
    didOpen = true
    resetSearch()
    firstRequest = url
    web.load(URLRequest(url: url, timeoutInterval: 35))
  }
  func clearLogin() async {
    guard !clearing else { return }
    clearing = true
    notice = nil
    resetSearch()
    firstRequest = nil
    web.stopLoading()
    web.navigationDelegate = nil
    web.uiDelegate = nil
    observations.removeAll()
    web = Self.make(dataStore)
    configure()
    host = ""
    didOpen = false
    loading = false
    await dataStore.removeData(
      ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    clearing = false
    notice = "已清除此平台在 Hunter 内的登录及站点数据。"
  }
  func snapshot(_ area: CGRect) async throws -> Data {
    let rect = area.intersection(web.bounds).integral
    guard rect.width > 25, rect.height > 14 else {
      throw CocoaError(.validationMissingMandatoryProperty)
    }
    let opts = WKSnapshotConfiguration()
    opts.rect = rect
    guard let data = try await web.takeSnapshot(configuration: opts).tiffRepresentation else {
      throw CocoaError(.fileReadUnknown)
    }
    return data
  }
  func webView(
    _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    guard let target = action.request.url, !action.shouldPerformDownload else {
      decisionHandler(.cancel)
      return
    }
    if action.targetFrame?.isMainFrame == false {
      decisionHandler(
        ["https", "about", "blob", "data"].contains(target.scheme?.lowercased() ?? "")
          ? .allow : .cancel)
      return
    }
    guard site.allows(target) else {
      if action.navigationType == .linkActivated { notice = "已阻止跳往其他网站或外部 App。请使用站内网页功能。" }
      decisionHandler(.cancel)
      return
    }
    if action.targetFrame == nil {
      decisionHandler(.cancel)
      webView.load(action.request)
    } else {
      decisionHandler(.allow)
    }
  }
  func webView(
    _ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
    decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
  ) {
    if response.isForMainFrame, let http = response.response as? HTTPURLResponse,
      http.statusCode >= 400
    {
      decisionHandler(.cancel)
      loading = false
      expectedSearch = false
      notice = "平台返回 HTTP \(http.statusCode)。请重试或进入首页搜索。"
      return
    }
    let valid = !response.isForMainFrame || response.response.url.map(site.allows) == true
    decisionHandler(valid && response.canShowMIMEType ? .allow : .cancel)
  }
  func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
    loading = true
    notice = nil
  }
  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    loading = false
    if expectedSearch {
      expectedSearch = false
      if webView.url?.path.hasPrefix("/search") == true {
        notice = nil
      } else {
        notice = "平台未进入结果页。请先在网页内登录，或复制关键词后使用网页搜索框。"
      }
    }
  }
  private func failed(_ error: Error) {
    loading = false
    let e = error as NSError
    if (e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled)
      || (e.domain == "WebKitErrorDomain" && e.code == 102)
    {
      return
    }
    notice = "页面未能载入（\(e.code)）。请检查网络，或从平台首页重试。"
  }
  func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    failed(error)
  }
  func webView(
    _ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
    withError error: Error
  ) { failed(error) }
  func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
    loading = false
    notice = "页面进程已退出，请重新加载。"
  }
}

struct WebPanel: NSViewRepresentable {
  let web: WKWebView
  func makeNSView(context: Context) -> WKWebView { web }
  func updateNSView(_ nsView: WKWebView, context: Context) {}
}
