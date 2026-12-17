import Foundation
import WebKit

struct StationProblem: Error {
  let message: String
  init(_ message: String) { self.message = message }
}

/// Search only in the top-level platform page. No cookies, account fields or page scripts
/// are read. A keyword is passed as an argument, never interpolated into JavaScript.
enum StationSearch {
  static func canSearch(_ path: String, on site: Site) -> Bool {
    switch site {
    case .red: return ["/", "/explore", "/search_result", "/search_result_ai"].contains(path)
    case .dy: return ["/", "/jingxuan", "/recommend"].contains(path) || path.hasPrefix("/search/")
    }
  }

  private struct Snapshot: Decodable {
    let state: String
    let cards: [Card]?
    struct Card: Decodable {
      let title: String
      let href: String
      let excerpt: String?
    }
  }

  private static let script = #"""
    const red = host === "www.xiaohongshu.com";
    const output = (state, cards) => JSON.stringify({state, cards});
    if (location.href === "about:blank") return output("waiting");
    if (location.protocol !== "https:" || location.host !== host) return output("away");
    const visible = e => !!e && !!e.getClientRects().length &&
      getComputedStyle(e).visibility !== "hidden" && !e.closest("[hidden],[aria-hidden=true]");
    const find = (sel, root=document) => [...root.querySelectorAll(sel)].find(visible);
    if (find('#captcha_container, #captcha-verify-container-main-page, .captcha-verify-container, iframe[src*="captcha"], iframe[src*="/verify/"], [data-e2e="captcha"]') ||
        /^\/(captcha|verify|website-login\/security)/.test(location.pathname)) return output("verify");
    if (find('.login-modal, .login-container, #douyin-login-new-id form, #douyin-login-new-id input[type=tel], #douyin-login-new-id canvas, [data-e2e="login-modal"], [role=dialog] input[autocomplete="one-time-code"]') ||
        /^\/login\b/.test(location.pathname)) return output("login");

    const path = location.pathname;
    const modern = red && path === "/search_result_ai";
    const result = red ? modern || path === "/search_result" : /^\/search\/[^/]+\/?$/.test(path);
    if (!result && !(red ? ["/","/explore"].includes(path) :
        ["/","/jingxuan","/recommend"].includes(path))) return output("away");
    let keyword = "";
    if (result) {
      try {
        keyword = red ? new URLSearchParams(location.search).get("keyword") :
          decodeURIComponent(path.split("/")[2]);
        // The new results page encodes the term twice. Preserve literal % and + in exact matches.
        if (modern && keyword && keyword !== term) keyword = decodeURIComponent(keyword);
      } catch { return output("away"); }
    }
    const matches = result && keyword === term;
    let field = find(red ? 'input#search-input' : 'input[data-e2e="searchbar-input"]');
    let button = red ? null : find('button[data-e2e="searchbar-button"]');
    if (red) {
      const box = field?.closest('.input-box');
      button = box && find('.search-icon', box);
      if (!field) {
        const content = find('.search-area-in-header, .search-box-in-content');
        if (content && !find('.wendian-btn.active, .wendian-btn.selected, .wendian-btn[aria-pressed="true"]',content)) {
          field = find('textarea', content);
          button = find('.submit-button', content);
        }
      }
    }
    if (action === "fill") {
      const multiline = red && field instanceof HTMLTextAreaElement;
      if (!field || (!multiline && field.type !== "text" && field.type !== "search") ||
          field.disabled || field.readOnly || !button) return output("waiting");
      field.focus();
      const proto = multiline ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
      Object.getOwnPropertyDescriptor(proto, "value").set.call(field, term);
      field.dispatchEvent(new Event("input", {bubbles:true}));
      return output("filled");
    }
    if (action === "submit") {
      if (!field || field.value !== term || !button || button.disabled) return output("changed");
      button.click();
      return output("submitted");
    }
    if (matches && find('[data-e2e="search-no-result"], .search-empty, .empty-result, .no-result'))
      return output("empty");
    if (matches && find('[aria-busy=true], .search-loading, [data-e2e="search-loading"]'))
      return output("pending");
    if (!result) return output(field && button ? "ready" : "waiting");

    const cards = [];
    const items = document.querySelectorAll(red ? 'section.note-item' :
      '[data-e2e="search-card"], [data-e2e="search-result-item"], li:has(a[href*="/video/"]), li:has(a[href*="/note/"])');
    for (const node of items) {
      if (!visible(node)) continue;
      const link = find(red ? 'a[href*="/search_result/"],a[href*="/explore/"]' :
        'a[href*="/video/"],a[href*="/note/"],a[href*="modal_id="]', node);
      const label = find(red ? '.title' : '[data-e2e="video-desc"],[data-e2e="search-card-title"],h2,h3', node);
      const title = (label?.innerText || link?.getAttribute("title") || "").trim();
      const desc = find(red ? '.note-desc,.description,.note-content' :
        '[data-e2e="search-card-desc"],[data-e2e="video-desc"]', node);
      const excerpt = (desc?.innerText || "").trim().slice(0, 320);
      if (title && title.length <= 300 && link && link.href.length <= 2048)
        cards.push({title,href:link.href,excerpt:excerpt===title ? "" : excerpt});
      if (cards.length >= 20) break;
    }
    if (!matches) return output(field && button ? "ready" : "waiting", cards);
    return output(cards.length ? "results" : "pending", cards);
    """#

  @MainActor private static func inspect(_ page: PlatformPage, term: String, action: String)
    async throws -> Snapshot
  {
    let raw = try await page.web.callAsyncJavaScript(
      script,
      arguments: [
        "host": page.site.startPage.host!, "term": term, "action": action,
      ], in: nil, contentWorld: .defaultClient)
    guard let text = raw as? String, text.utf8.count < 180_000 else {
      throw StationProblem("未能读取站内搜索状态。")
    }
    return try JSONDecoder().decode(Snapshot.self, from: Data(text.utf8))
  }

  private static func hits(_ snapshot: Snapshot, site: Site) -> [PublicHit] {
    var seen = Set<String>()
    return (snapshot.cards ?? []).compactMap { card in
      guard let link = site.source(card.href), link.host == site.startPage.host,
        let id = link.path.split(separator: "/").last, seen.insert(String(id)).inserted
      else { return nil }
      // Keep the original site-provided link until the session can associate it with a queued note.
      return PublicHit(title: card.title.trim, url: link, excerpt: card.excerpt)
    }
  }

  @MainActor static func run(
    term: String, page: PlatformPage,
    progress: (String) -> Void
  ) async throws -> [PublicHit] {
    try Task.checkCancellation()
    let web = page.web
    guard !page.clearing else { throw CancellationError() }
    let home = page.site.startPage
    let path = web.url?.path ?? ""
    let canReuse =
      web.url?.host == home.host && web.url?.scheme == "https"
      && canSearch(path, on: page.site)
    if !canReuse || page.notice != nil {
      page.open(home)
    }
    progress("正在连接站内搜索框")
    var action = "check"
    var previous = Set<URL>()
    var candidate: [PublicHit]?
    var submitted = false
    var verification = false
    var attempts = 0
    let clock = ContinuousClock()
    var deadline = clock.now + .seconds(24)
    var limit = clock.now + .seconds(300)
    var ready = 0
    while clock.now < deadline && clock.now < limit {
      try await Task.sleep(for: .milliseconds(350))
      guard page.web === web, !page.clearing else { throw CancellationError() }
      if let notice = page.notice { throw StationProblem(notice) }
      // WebKit publishes the provisional URL while JavaScript still runs in the previous document.
      guard !web.isLoading, let url = web.url, page.site.allows(url), url.host == home.host else {
        continue
      }
      let snapshot: Snapshot
      do {
        snapshot = try await inspect(page, term: term, action: action)
      } catch {
        try Task.checkCancellation()
        if web.isLoading || web.url != url { continue }
        throw StationProblem("未能操作网页的搜索框，请检查平台页面后重试。")
      }
      try Task.checkCancellation()
      guard web === page.web else { throw CancellationError() }
      if web.url != url && snapshot.state != "submitted" { continue }
      if snapshot.state == "login" || snapshot.state == "verify" {
        if page.site == .red {
          try await page.requireRedLogin(progress: progress)
          action = "check"
          submitted = false
          candidate = nil
          ready = 0
          deadline = clock.now + .seconds(24)
          limit = clock.now + .seconds(300)
          progress("登录已恢复，继续搜索")
          continue
        }
        progress(snapshot.state == "login" ? "请在下方登录，完成后自动继续" : "请在下方完成平台验证，随后自动继续")
        verification = true
        action = "check"
        ready = 0
        deadline = clock.now + .seconds(24)
        continue
      }
      if verification {
        verification = false
        submitted = false
        progress("正在恢复搜索")
      }
      switch snapshot.state {
      case "filled":
        action = "submit"
      case "submitted":
        action = "check"
        submitted = true
        attempts += 1
        deadline = clock.now + .seconds(24)
        progress("已提交，正在等待结果")
      case "ready" where !submitted:
        // Give the website time to attach handlers and show any required verification.
        ready += 1
        guard ready >= 2 else { continue }
        guard attempts < 2 else { throw StationProblem("平台仍要求登录或验证，已暂停搜索。") }
        previous = Set(hits(snapshot, site: page.site).map(\.url))
        progress("正在填写并提交关键词")
        action = "fill"
      case "results", "empty":
        let cards = hits(snapshot, site: page.site)
        guard snapshot.state == "empty" || !cards.isEmpty else {
          candidate = nil
          continue
        }
        // Some adjacent queries have identical cards. Carry none of the previous titles
        // forward, but allow the rest of the batch to run after a stable matching route.
        if !previous.isEmpty && previous == Set(cards.map(\.url)) {
          if submitted && clock.now >= deadline - .seconds(20) { return [] }
          candidate = nil
          continue
        }
        if candidate == cards { return cards }
        candidate = cards
        progress("正在核对本组搜索结果")
      case "changed":
        throw StationProblem("搜索框内容发生变化，已停止提交。")
      case "away":
        throw StationProblem("网页已离开站内搜索，自动任务已停止。")
      default:
        candidate = nil
      }
    }
    if verification { throw StationProblem("等待登录或验证超时，已保留未完成的关键词。") }
    throw StationProblem(
      submitted || candidate != nil
        ? "平台没有返回可核对的新结果，已保留网页和搜索词。" : "未找到可用的站内搜索框，请检查页面是否加载成功。")
  }
}
