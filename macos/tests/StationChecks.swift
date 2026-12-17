import AppKit
import SwiftUI
import WebKit

/// Real WKWebView with local fixtures. No cookies, remote pages, OpenAI calls or clipboard writes.
@main struct StationChecks {
  @MainActor static func main() {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    Task { @MainActor in
      do {
        try await check()
        print("Passed in-app search checks.")
        exit(0)
      } catch {
        print("Station check failed", error)
        exit(1)
      }
    }
    NSApp.run()
  }

  struct Failure: Error { let reason: String }

  @MainActor static func wait(_ label: String, until done: () -> Bool) async throws {
    for _ in 0..<100 {
      if done() { return }
      try await Task.sleep(for: .milliseconds(100))
    }
    throw Failure(reason: label)
  }

  @MainActor static func check() async throws {
    let window = NSWindow(
      contentRect: NSRect(x: -4000, y: 0, width: 1000, height: 720),
      styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    let clip = NSPasteboard.general.changeCount
    for site in Site.allCases {
      let store = Store(persistent: false)
      store.useAI = false
      store.selectProduct("定制眼镜")
      store.switchPlatform(site)
      let page = store.page
      let web = page.web
      if site == .red {
        window.contentView = NSHostingView(rootView: Desk(s: store))
      } else {
        window.contentView = web
      }
      window.orderBack(nil)
      web.loadHTMLString(fixture(site), baseURL: site.startPage)
      try await wait("fixture load") { !web.isLoading && web.url == site.startPage }
      let term = "定制镜框 & '测' #1"
      if site == .red {
        // No CLI or site search before explicit account confirmation, even after closing a prompt.
        store.executable = "/missing-codex"
        store.research()
        try await wait("native sign in") { page.account.crop != nil }
        try await wait("clipped native code") {
          web.superview is CodeViewport && web.visibleRect == page.account.crop
        }
        for height in [690, 790, 850] {
          window.setContentSize(NSSize(width: 1100, height: height))
          try await Task.sleep(for: .milliseconds(1000))
          guard
            let geometry = try await web.evaluateJavaScript(
              """
              (() => {
                const r = document.querySelector("canvas").getBoundingClientRect()
                return [innerHeight, r.x, r.y, r.width, r.height]
              })()
              """) as? [Double], geometry.count == 5
          else { throw Failure(reason: "missing code") }
          let image = CGRect(
            x: geometry[1], y: geometry[2], width: geometry[3], height: geometry[4])
          guard abs(geometry[0] - web.bounds.height) < 1,
            web.visibleRect.contains(image.insetBy(dx: -6, dy: -6))
          else {
            throw Failure(
              reason:
                "QR clipped at height \(height), viewport \(geometry[0]) of \(web.bounds.height), image \(image), visible \(web.visibleRect)"
            )
          }
        }
        print("QR edges and surrounding margin passed at three window heights")
        precondition(store.searching && !store.configuring && store.plans.isEmpty)
        _ = try await web.evaluateJavaScript(
          "document.querySelector('.qrcode').append('二维码已过期');true")
        try await wait("expired") { page.account == .expired && page.account.crop == nil }
        _ = try await web.evaluateJavaScript(
          """
          document.querySelector('aside').hidden=true;
          document.querySelector('main').innerHTML='<a href="/user/profile/other">作者</a>';
          document.querySelector('nav').insertAdjacentHTML('afterend','<div class="side-bar"><span class="avatar">访客</span></div>');true
          """)
        try await Task.sleep(for: .milliseconds(1150))
        precondition(store.searching && !store.configuring && page.account != .connected)
        store.cancelSearch()
        precondition(!store.searching && page.account == .unknown)
        _ = try await web.evaluateJavaScript(
          """
          document.querySelector('aside').hidden=false;
          document.querySelector('.qrcode').lastChild.remove();true
          """)
        store.configureAccount()
        try await wait("account settings") { store.accountOnly && page.account.crop != nil }
        // The signed-in home page can hide the header search field. Authentication is separate.
        _ = try await web.evaluateJavaScript(
          """
          document.querySelector('header').style.display='none';
          document.querySelector('aside').hidden=true;
          document.querySelector('nav').hidden=false;true
          """)
        try await wait("signed in despite hidden header") {
          page.account == .connected && !store.searching && !store.accountOnly
            && store.searchStatus.contains("已登录") && web.visibleRect.width <= 1
        }
        print("Account connected without a visible search field, QR dismissed")
        _ = try await web.evaluateJavaScript(
          """
          document.querySelector('nav').hidden=true;
          document.querySelector('header').style.display='';
          document.querySelector('aside').hidden=false;true
          """)
        store.runTerms([term])
        try await wait("direct login") { page.account.crop != nil }
        _ = try await web.evaluateJavaScript("document.querySelector('aside').append('扫码成功');true")
        try await wait("confirm on phone") { page.account == .confirm && page.account.crop == nil }
        // The current home page renders search in the content column, not the hidden header.
        _ = try await web.evaluateJavaScript(
          """
          document.querySelector('header').style.display='none';
          document.querySelector('main').insertAdjacentHTML('beforebegin',
            '<div class="search-box-in-content"><textarea></textarea><div class="submit-button">搜索</div></div>');
          document.querySelector('textarea').oninput=e=>model=e.target.value;
          document.querySelector('.submit-button').onclick=document.querySelector('button').onclick;
          true
          """)
        print("Account settings, search preflight, expiry, dismiss and confirmation passed")
      } else {
        store.runTerms([term])
        try await wait("login prompt") { store.searchStatus.contains("请在下方登录") }
      }
      guard web.url == site.startPage else {
        throw Failure(reason: "left search form during login")
      }
      let before = try await web.evaluateJavaScript("sent.length") as? Int
      precondition(before == 0)
      _ = try await web.evaluateJavaScript(
        "document.querySelector('aside').remove(); document.querySelector('nav').hidden=false; true"
      )
      try await wait("automatic submit and collection") {
        !store.searching && store.entries.count == 2
      }
      let sent = try await web.evaluateJavaScript("sent") as? [String]
      precondition(sent == [term])
      if site == .red {
        precondition(
          !store.showingSite && page.account == .connected
            && (web.window == nil || web.visibleRect.width <= 1))
        // A second search starts from the results page, not the home page.
        _ = try await web.evaluateJavaScript(
          """
          document.querySelector('.search-box-in-content').className='search-area-in-header';
          true
          """)
      }
      precondition(store.destination == .results && store.entries.last?.kind == .protected)
      precondition(!store.entries.contains { $0.line.contains("验光单") })
      let item = store.entries[0]
      precondition(item.origin == .post && item.stage == .reply && !item.draft.isEmpty)
      precondition(item.site == site && item.url?.host == site.startPage.host)
      precondition(item.url?.query == nil && store.raw.isEmpty && store.link.isEmpty)
      guard let work = item.url else { throw Failure(reason: "missing note link") }
      let original = page.originalLink(for: work)
      precondition(original.path == work.path && original.host == work.host)
      precondition(original.query == (site == .red ? "tracking=1" : nil))
      if site == .red {
        page.rememberResult(work.appending(queryItems: [.init(name: "code", value: "forbidden")]))
        precondition(page.originalLink(for: work) == original)
      }
      precondition(NSPasteboard.general.changeCount == clip)
      print(site.rawValue, "login pause, auto-resume, exact search, queue and draft passed")
      // Run the real Codex completion handler against a deterministic CLI and two successive searches.
      let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
      defer { try? FileManager.default.removeItem(at: dir) }
      let cli = dir.appendingPathComponent("codex")
      try Data(
        """
        #!/bin/sh
        cat > /dev/null
        echo '{"keywords":["镜架停产","镜架停产","窄镜架"],"pages":[]}' > result.json
        """.utf8
      ).write(to: cli)
      try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
      store.executable = cli.path
      store.raw = "保留原稿"
      store.research()
      try await wait("CLI to sequential searches") { !store.searching }
      let terms = try await web.evaluateJavaScript("sent") as? [String]
      guard terms == [term, "镜架停产", "窄镜架"], store.entries.count == 4,
        store.retryTerms.isEmpty, store.raw == "保留原稿"
      else { throw Failure(reason: store.searchStatus) }
      store.runTerms(["窄镜架"])
      try await wait("reuse matching page") { !store.searching }
      precondition(store.entries.count == 4)
      if site == .red {
        // The classic page and its single-encoded keyword remain supported.
        _ = try await web.evaluateJavaScript(
          """
          document.querySelector('.search-area-in-header').remove();
          document.querySelector('header').style.display='';
          history.replaceState({},'', '/search_result?keyword='+encodeURIComponent(model));true
          """)
        store.runTerms(["窄镜架"])
        try await wait("classic search result") { !store.searching }
        precondition(store.retryTerms.isEmpty && store.entries.count == 4)
        // Unknown pages must still pause. Resume from the new search route without losing drafts.
        _ = try await web.evaluateJavaScript(
          """
          const originalSubmit = document.querySelector('button').onclick;
          document.querySelector('button').onclick=()=>history.replaceState({},'', '/other-page');
          true
          """)
        store.runTerms(["夹头 100% + 加宽"])
        try await wait("pause on unrelated page") { !store.searching }
        precondition(store.retryTerms == ["夹头 100% + 加宽"] && store.entries.count == 4)
        precondition(store.searchStatus.contains("离开站内搜索"))
        _ = try await web.evaluateJavaScript(
          """
          document.querySelector('button').onclick=originalSubmit;
          history.replaceState({},'', '/search_result_ai?keyword='+encodeURIComponent(encodeURIComponent('窄镜架')));
          true
          """)
        store.runTerms(store.retryTerms)
        try await wait("resume after pause") { !store.searching }
        let resumed = try await web.evaluateJavaScript("sent") as? [String]
        precondition(resumed == [term, "镜架停产", "窄镜架", "夹头 100% + 加宽"])
        precondition(store.retryTerms.isEmpty && store.entries.count == 5 && store.raw == "保留原稿")
        print("Classic and new result routes, unrelated page pause and exact retry passed")
      }
      _ = try await web.evaluateJavaScript(
        """
        document.body.insertAdjacentHTML('afterbegin','<div id="captcha_container">安全验证</div>');true
        """)
      store.runTerms(["取消测试"])
      try await wait("verification") {
        site == .red ? page.account == .verify : store.searchStatus.contains("完成平台验证")
      }
      if site == .red {
        try await wait("interactive platform verification") {
          web.window != nil && !(web.superview is CodeViewport) && web.bounds.width > 400
        }
      }
      store.switchPlatform(site == .red ? .dy : .red)
      _ = try await web.evaluateJavaScript(
        "document.getElementById('captcha_container').remove();true")
      try await Task.sleep(for: .milliseconds(650))
      let count = try await web.evaluateJavaScript("sent.length") as? Int
      let expected = site == .red ? 4 : 3
      precondition(!store.searching && store.entries.count == expected + 1 && count == expected)
      store.clearWorkspace()
      precondition(page.originalLink(for: work) == work)
      precondition(NSPasteboard.general.changeCount == clip)
      print(
        site.rawValue,
        "Codex batch, deduplication, verification, cancellation and draft preservation passed")
    }
    withExtendedLifetime(window) {}
  }

  static func fixture(_ site: Site) -> String {
    let red = site == .red
    let login = red ? "class='login-modal'" : "id='douyin-login-new-id'"
    let input = red ? "id='search-input'" : "data-e2e='searchbar-input'"
    let button = red ? "class='search-icon'" : "data-e2e='searchbar-button'"
    let path = red ? "/search_result_ai?keyword=" : "/search/"
    let card = red ? "class='note-item'" : "data-e2e='search-card'"
    let title = red ? "class='title'" : "data-e2e='video-desc'"
    let link = red ? "/search_result/123456789012345678901234" : "/video/123456789012"
    return """
      <!doctype html><meta charset="utf-8">
      <meta http-equiv="Content-Security-Policy" content="default-src 'none';script-src 'unsafe-inline';style-src 'unsafe-inline'">
      <style>
        .login-modal { position:fixed; inset:0; height:100vh }
        .qrcode { position:absolute; left:320px; top:calc(50% - 76px); padding:16px }
        canvas { display:block }
      </style>
      <aside \(login)><form>扫码登录</form><div class="qrcode"><canvas width="128" height="128"></canvas></div></aside>
      <nav hidden class="side-bar"><a href="/user/profile/example">我</a></nav>
      <header><div class="input-box"><input \(input)><button \(button)>搜索</button></div></header>
      <main></main><script>
      const sent=[], field=document.querySelector('input'), results=document.querySelector('main');
      let model='';
      field.oninput=()=>model=field.value;
      document.querySelector('button').onclick=()=>{
        sent.push(model);
        history.replaceState({},'', '\(path)'+encodeURIComponent(\(red ? "encodeURIComponent(model)" : "model")));
        const card=(id, text, prefix="") =>
          `<section \(card)><a href="${prefix}\(link)${id}?tracking=1"><span \(title)>${text}</span></a></section>`;
        setTimeout(()=>results.innerHTML=
          card(sent.length, "想定制一副155mm宽的镜框，能做吗？")+
          card(1, "想定制一副155mm宽的镜框，能做吗？")+
          card(8, "验光单能定做镜架吗？")+
          card(9, "想定做一副155mm宽的镜框，多少钱？", "https://example.org"), 800);
      };
      </script>
      """
  }
}
