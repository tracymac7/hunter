import SwiftUI
import WebKit

enum RedAccount: Equatable {
  case unknown, checking
  case scan(CGRect)
  case confirm, verify, expired, connected
  case failed(String)
  var label: String {
    switch self {
    case .unknown: return "待配置"
    case .checking: return "检查中"
    case .scan: return "等待扫码"
    case .confirm: return "待手机确认"
    case .verify: return "待平台验证"
    case .expired: return "二维码已过期"
    case .connected: return "已登录"
    case .failed: return "未确认登录"
    }
  }
  var needsUser: Bool {
    switch self {
    case .scan, .expired, .verify, .confirm: return true
    default: return false
    }
  }
  var crop: CGRect? {
    guard case .scan(let rect) = self else { return nil }
    // Keep part of the site's white surround inside the clip, including fractional edges.
    return rect.insetBy(dx: -8, dy: -8).integral
  }

  // Read only visibility and layout. Leave all image data, form values and credentials in WebKit.
  fileprivate static let inspect = #"""
    if (location.origin !== "https://www.xiaohongshu.com") return ["waiting"];
    const visible = e => e && e.getClientRects().length && getComputedStyle(e).visibility !== 'hidden'
      && !e.closest('[hidden],[aria-hidden=true]') && e.offsetWidth && e.offsetHeight;
    const first = (selector, root=document) => [...root.querySelectorAll(selector)].find(visible);
    if (first('#captcha_container, #captcha-verify-container-main-page, .captcha-verify-container, iframe[src*="captcha"], iframe[src*="/verify/"], [data-e2e="captcha"]')
        || /^\/(captcha|verify|website-login\/security)/.test(location.pathname)) return ["verify"];
    const modal = first('.login-modal,.login-container');
    if (modal) {
      const qr = first('.qrcode, .qr-code',modal);
      const message = qr?.innerText || "";
      if (/失效|过期|刷新/.test(message)) return ["expired"];
      if (/已扫码|扫码成功|手机上确认|手机端确认/.test(modal.innerText)) return ["confirm"];
      const image = first('img.qrcode-img, .qrcode canvas, .qr-code canvas',modal);
      if (!image || (image.tagName === 'IMG' && (!image.complete || !image.naturalWidth))) return ["waiting"];
      const r = image.getBoundingClientRect();
      if (r.x<0 || r.y<0 || r.right>innerWidth || r.bottom>innerHeight ||
          r.width<85 || r.width>256 || Math.abs(r.width-r.height)>4) return ["waiting"];
      return ["scan",r.x,r.y,r.width,r.height];
    }
    const login = first('.side-bar button.login-btn, button#login-btn');
    if (login) {
      if (requestLogin) login.click();
      return ["guest"];
    }
    // Signed-in pages may hide the header search field. Require an own-profile
    // link in navigation, never just an avatar or a link on a post.
    const profile = first('.side-bar a[href*="/user/profile/"]');
    return profile && profile.origin === location.origin && /^\/user\/profile\/[^/]+\/?$/.test(profile.pathname)
      ? ["connected"] : ["waiting"];
    """#
}

// Changes can prompt a fresh check, never establish login. No cookie values are read.
@MainActor private final class SessionSignal: NSObject, WKHTTPCookieStoreObserver {
  var changed = false
  func cookiesDidChange(in cookieStore: WKHTTPCookieStore) { changed = true }
}

extension PlatformPage {
  private func hasSignedInHome() async -> Bool {
    guard !web.isLoading, notice == nil, web.url == site.startPage else { return false }
    let result = try? await web.callAsyncJavaScript(
      RedAccount.inspect, arguments: ["requestLogin": false], in: nil, contentWorld: .defaultClient)
    return (result as? [String]) == ["connected"] && !web.isLoading && web.url == site.startPage
  }

  func requireRedLogin(progress: (String) -> Void) async throws {
    guard site == .red else { return }
    try Task.checkCancellation()
    let view = web
    let clock = ContinuousClock()
    var deadline = clock.now + .seconds(25)
    var requested = false
    var confirmations = 0
    var waiting = false
    let signal = SessionSignal()
    let cookies = dataStore.httpCookieStore
    var probe: PlatformPage?
    var probeDeadline = clock.now
    var nextProbe = clock.now
    var fallback: ContinuousClock.Instant?
    var checkingOnly = false
    cookies.add(signal)
    defer {
      cookies.remove(signal)
      probe?.web.stopLoading()
    }
    func present(_ state: RedAccount, _ message: String) {
      if account != state { account = state }
      progress(message)
    }
    func reload(checkOnly: Bool = false) {
      probe?.web.stopLoading()
      probe = nil
      signal.changed = false
      checkingOnly = checkOnly
      view.pageZoom = 1
      loginAction = nil
      requested = false
      confirmations = 0
      waiting = false
      deadline = clock.now + .seconds(25)
      present(.checking, "正在检查小红书登录状态")
      open(site.startPage)
    }
    present(.checking, "正在检查小红书登录状态")
    let path = view.url?.path ?? ""
    let challenge = path.has("^(?:/captcha|/verify|/website-login/security)")
    if view.url?.host != site.startPage.host || notice != nil
      || (!challenge
        && (view.pageZoom != 1 || !["/explore", "/search_result", "/"].contains(path)))
    {
      reload()
    }
    while true {
      try await Task.sleep(for: .milliseconds(450))
      guard web === view, !clearing else { throw CancellationError() }
      if let loginAction {
        reload(checkOnly: loginAction == .check)
        continue
      }
      if let notice { throw StationProblem(notice) }
      guard clock.now < deadline else {
        if waiting && account != .verify && !checkingOnly {
          reload(checkOnly: true)
          continue
        }
        throw StationProblem("暂时无法确认小红书账号，请重新检查或查看平台验证。")
      }
      guard !view.isLoading, let url = view.url, site.allows(url), url.host == site.startPage.host
      else { continue }
      let value: Any?
      do {
        value = try await view.callAsyncJavaScript(
          RedAccount.inspect,
          arguments: [
            "requestLogin": !requested && !checkingOnly
          ], in: nil, contentWorld: .defaultClient)
      } catch {
        try Task.checkCancellation()
        if view.isLoading || view.url != url { continue }
        throw StationProblem("暂时无法检查登录状态，请重试。")
      }
      try Task.checkCancellation()
      guard web === view, view.url == url, loginAction == nil,
        let result = value as? [Any], let kind = result.first as? String
      else { continue }
      if kind != "connected" { confirmations = 0 }
      if checkingOnly && ["guest", "scan", "expired"].contains(kind) {
        throw StationProblem("小红书还没有确认登录。若手机已确认，请稍后重新检查。")
      }
      if ["scan", "expired", "confirm", "verify"].contains(kind), !waiting {
        waiting = true
        signal.changed = false
        nextProbe = clock.now + .seconds(2)
        // Check once even if the page stays frozen without any WebKit event.
        fallback = clock.now + .seconds(12)
        deadline = clock.now + .seconds(300)
      }
      // The original QR can remain visible after the phone confirms. Check a
      // fresh home page in the same session without disturbing a valid QR.
      if ["scan", "confirm", "expired"].contains(kind) {
        if let home = probe {
          let signedIn = await home.hasSignedInHome()
          try Task.checkCancellation()
          guard web === view, !clearing, view.url == url, !view.isLoading, loginAction == nil else {
            continue
          }
          if signedIn {
            reload(checkOnly: true)
            continue
          }
          if clock.now >= probeDeadline || home.notice != nil {
            home.web.stopLoading()
            probe = nil
          }
        } else if dataStore.isPersistent && clock.now >= nextProbe
          && (signal.changed || fallback.map { clock.now >= $0 } == true)
        {
          let home = PlatformPage(site, dataStore: dataStore)
          home.web.frame = CGRect(x: 0, y: 0, width: 1200, height: 540)
          home.open(site.startPage)
          probe = home
          probeDeadline = clock.now + .seconds(8)
          nextProbe = clock.now + .seconds(15)
          fallback = nil
          signal.changed = false
        }
      } else if let home = probe {
        home.web.stopLoading()
        probe = nil
      }
      switch kind {
      case "connected":
        if account.needsUser { present(.checking, "正在确认小红书登录状态") }
        confirmations += 1
        if confirmations >= 2 {
          present(.connected, "小红书已登录")
          return
        }
      case "scan":
        guard let a = Array(result.dropFirst()) as? [Double], a.count == 4 else { continue }
        present(
          .scan(CGRect(x: a[0], y: a[1], width: a[2], height: a[3])),
          "请用小红书 App 扫码并在手机上确认")
      case "confirm":
        if account != .confirm { signal.changed = true }
        present(.confirm, "已扫码，请在手机上确认登录")
      case "expired": present(.expired, "二维码已过期，请刷新")
      case "verify": present(.verify, "请完成小红书的额外验证")
      case "guest":
        requested = true
        present(.checking, "正在获取小红书登录二维码")
      default:
        if account.needsUser {
          present(.checking, "正在确认小红书登录状态")
          deadline = clock.now + .seconds(25)
          waiting = false
        }
      }
    }
  }
}

// Host the original official QR directly. The native clip cannot receive clicks or
// keyboard input. Never copy a login image, read its source, or create a second session.
final class CodeViewport: NSView {
  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  func display(_ web: WKWebView, rect: CGRect?) {
    clipsToBounds = true
    if web.superview !== self {
      web.removeFromSuperview()
      web.autoresizingMask = []
      addSubview(web)
    }
    // Keep the centered login dialog below the title bar even at Hunter's minimum height.
    // Moving the web view under the title bar changes WebKit's viewport and shifts the code.
    let size = CGSize(width: 1200, height: 540)
    let origin = CGPoint(x: -(rect?.minX ?? size.width + 1), y: -(rect?.minY ?? size.height / 2))
    let frame = CGRect(origin: origin, size: size)
    if web.frame != frame { web.frame = frame }
  }
}

private struct CodeWindow: NSViewRepresentable {
  let web: WKWebView
  let crop: CGRect?
  func makeNSView(context: Context) -> CodeViewport { CodeViewport() }
  func updateNSView(_ container: CodeViewport, context: Context) {
    container.display(web, rect: crop)
  }
  static func dismantleNSView(_ container: CodeViewport, coordinator: ()) {
    for view in container.subviews { view.removeFromSuperview() }
  }
}

struct RedSettingsRow: View {
  @ObservedObject var store: Store
  @ObservedObject var page: PlatformPage
  var body: some View {
    HStack(spacing: 8) {
      Image(
        systemName: page.account == .connected
          ? "person.crop.circle.badge.checkmark" : "person.crop.circle"
      )
      .font(.title2).foregroundStyle(accent)
      VStack(alignment: .leading, spacing: 2) {
        Text("小红书账号").font(.headline)
        Text(page.account.label).font(.callout).foregroundStyle(.secondary)
      }
      Spacer()
      Button("账号设置") { store.configureAccount() }
        .disabled(store.searching || store.busy || page.clearing)
    }.padding(12).background(cream, in: RoundedRectangle(cornerRadius: 10))
  }
}

struct RedDashboard: View {
  @ObservedObject var store: Store
  @ObservedObject var page: PlatformPage
  @State private var confirmClear = false
  private var crop: CGRect? { page.account.crop }
  private var waiting: Bool { store.searching && !store.accountOnly }
  private var title: String {
    switch page.account {
    case .unknown: return "先登录小红书，再开始搜索"
    case .checking: return "正在检查小红书账号"
    case .scan: return "扫码登录小红书"
    case .expired: return "二维码已过期"
    case .confirm: return "请在手机上确认登录"
    case .connected:
      if !store.retryTerms.isEmpty { return "搜索已暂停" }
      return store.searching ? "正在搜索小红书" : "小红书已登录"
    case .verify: return "需要平台验证"
    case .failed: return "暂时无法确认登录"
    }
  }
  @ViewBuilder private var details: some View {
    switch page.account {
    case .unknown:
      Text("用小红书 App 扫码一次，后续搜索会自动检查登录状态。")
      Button("配置小红书账号") { store.configureAccount() }
        .buttonStyle(.borderedProminent).tint(accent).controlSize(.large)
    case .scan, .confirm, .expired:
      Text(page.account == .confirm ? "已扫码，正在等待手机确认。" : "打开小红书 App 扫码，并在手机上确认登录。")
      if waiting { Text("已保留当前任务，登录后会自动继续。").foregroundStyle(accent) }
      HStack {
        Button("我已确认，检查登录") { page.loginAction = .check }
          .buttonStyle(.borderedProminent).tint(accent)
        if page.account != .confirm {
          Button("刷新二维码") { page.loginAction = .refresh }
        }
      }
      .controlSize(.large)
    case .connected:
      Text(store.searchStatus.isEmpty ? "输入需求或关键词即可搜索。" : store.searchStatus)
      if !store.retryTerms.isEmpty {
        Button("继续未完成的搜索") { store.runTerms(store.retryTerms) }
          .buttonStyle(.borderedProminent).tint(accent)
      } else if !store.searching && !store.entries.isEmpty {
        Button("查看答疑队列（\(store.entries.count)）") { store.destination = .review }
          .buttonStyle(.borderedProminent).tint(accent)
      }
    case .failed(let message):
      Text(message)
      Button("重新检查并继续") { store.retryAccount() }
        .buttonStyle(.borderedProminent).tint(accent)
    case .checking: Text(store.searchStatus)
    case .verify: EmptyView()
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Label("小红书", systemImage: "person.crop.circle").font(.headline)
        Spacer()
        if !store.searching {
          Menu("更多") {
            Button("查看平台原页") { store.showPlatform() }
            Button("清除小红书登录…", role: .destructive) { confirmClear = true }
          }.fixedSize()
        }
      }.padding(.horizontal, 18).frame(height: 48).background(.white)
      Divider()
      Spacer()
      VStack(spacing: 15) {
        if crop == nil {
          if page.account == .checking || (page.account == .connected && store.searching) {
            ProgressView().controlSize(.regular)
          } else {
            Image(
              systemName: page.account == .connected ? "checkmark.circle.fill" : "qrcode.viewfinder"
            )
            .font(.system(size: 36)).foregroundStyle(accent)
          }
        }
        Text(title).font(.title2.bold()).foregroundStyle(ink)
        CodeWindow(web: page.web, crop: crop)
          .id(ObjectIdentifier(page.web))
          .frame(width: crop?.width ?? 1, height: crop?.height ?? 1)
          .clipped().allowsHitTesting(false).accessibilityHidden(true)
          .padding(crop == nil ? 0 : 16)
          .background(.white, in: RoundedRectangle(cornerRadius: 12))
          .overlay(RoundedRectangle(cornerRadius: 12).stroke(ink.opacity(crop == nil ? 0 : 0.10)))
        details
        if store.searching {
          Button(store.accountOnly ? "取消登录" : "取消任务") { store.cancelSearch() }
            .keyboardShortcut(.cancelAction)
        }
        Divider()
        Label {
          Text(verbatim: "小红书登录 · www.xiaohongshu.com")
        } icon: {
          Image(systemName: "lock")
        }
        .font(.callout).foregroundStyle(.secondary)
      }
      .multilineTextAlignment(.center).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
      .padding(30).frame(width: 460)
      .background(.white, in: RoundedRectangle(cornerRadius: 18))
      .overlay(RoundedRectangle(cornerRadius: 18).stroke(ink.opacity(0.08)))
      Spacer()
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .disabled(page.clearing || store.busy)
      .alert("清除小红书登录？", isPresented: $confirmClear) {
        Button("取消", role: .cancel) {}
        Button("清除", role: .destructive) {
          store.cancelSearch()
          store.searchStatus = ""
          Task { await page.clearLogin() }
        }
      } message: {
        Text("移除 Hunter 中的小红书登录及站点数据。抖音和 Codex 不受影响。")
      }
  }
}
