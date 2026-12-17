import AppKit
import WebKit

@main @MainActor struct ProductChecks {
  static let game = "无畏契约代练"
  static let frames = "定制眼镜"
  static func hit(_ n: Int, _ title: String) -> PublicHit {
    let url = URL(
      string: "https://www.xiaohongshu.com/explore/12345678901234567890123\(n)?tracking=private")!
    return PublicHit(title: title, url: url, excerpt: "公开摘要")
  }
  static func main() {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    Task { @MainActor in
      do {
        try await check()
        print("Product checks passed.")
        exit(0)
      } catch {
        print("Product checks failed", error)
        exit(1)
      }
    }
    NSApp.run()
  }
  static func wait(_ store: Store) async throws {
    for _ in 0..<120 {
      if !store.working { return }
      try await Task.sleep(for: .milliseconds(50))
    }
    fatalError(store.searchStatus)
  }
  static func checkNotes() async {
    let source = PlatformPage(.red, persistent: false)
    let hit = hit(1, "瓦代练怎么收费？")
    source.rememberResult(hit.url)
    let item = Engine().candidate(
      hit.title, site: .red, origin: .post, url: source.resultAddress(hit.url), product: game,
      term: game, useAI: true)
    let rows: [(String, String, String, NoteContent)] = [
      (hit.title, "我要找人帮忙", "", .text("我要找人帮忙")),
      ("其他标题", "我要找人帮忙", "", .unavailable),
      (hit.title, "", "", .noText),
      (hit.title, "正文", "<div class='login-modal'>登录</div>", .verification),
    ]
    for (title, body, warning, expected) in rows {
      let result = await NoteContent.read(item, source: source) { page, link in
        precondition(link == hit.url)
        page.web.loadHTMLString(
          """
          <!doctype html><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src 'none'">
          \(warning)<article id="noteContainer"><h1 id="detail-title">\(title)</h1>
          <div id="detail-desc">\(body)</div><div class="comments-container">不要读取评论</div></article>
          """, baseURL: link)
      }
      precondition(result == expected, "Note check failed: \(result) instead of \(expected)")
    }
    print("Note matching, description-only extraction, no text and login checks passed.")
  }
  static func check() async throws {
    await checkNotes()
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let cli = dir.appendingPathComponent("codex")
    func install(_ command: String) throws {
      let script = """
        #!/bin/sh
        set -eu
        test "$1" != --search
        grep -q "明确需求" schema.json
        cat > input.txt
        grep -q '无畏契约代练' input.txt
        if grep -E 'tracking=|xiaohongshu.com|123456789012|13800000000|镜架旧草稿|不得外发' input.txt; then exit 1; fi
        \(command)
        """
      try Data(script.utf8).write(to: cli)
      try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
    }
    let store = Store(persistent: false) { _ in fatalError("Search must not publish") }
    store.executable = cli.path
    store.selectProduct(frames)
    store.useAI = false
    let glasses = hit(0, "镜框停产了，能不能找人定制镜架？")
    precondition(store.enqueueTitles([glasses], term: frames) == 1)
    store.entries[0].draft = "镜架旧草稿"
    let glassesID = store.entries[0].id
    store.raw = "不得外发"
    store.plans[.red] = SearchPlan(terms: [frames], pages: [])
    store.topic = game
    precondition(store.pendingComments.items.isEmpty)
    store.selectProduct(game)
    precondition(store.entries.isEmpty && store.plans.isEmpty && store.raw.isEmpty)
    store.useAI = true
    let hits = [
      hit(1, "瓦代练怎么收费？"), hit(2, "代练接单"), hit(3, "游戏心得分享"), hit(4, "手机壳测评"),
      hit(5, "瓦代"), hit(6, "电话13800000000"), hit(7, "已经找到代练了，勿扰"),
    ]
    precondition(
      store.enqueueTitles(hits, term: game) == 7 && store.enqueueTitles(hits, term: game) == 0)
    precondition(store.pendingCount == 5 && store.count(.skip) == 2)
    precondition(
      !store.entries.contains { $0.line.contains("13800000000") || $0.url?.query != nil })
    precondition(store.page.originalLink(for: store.entries[0].url!) == hits[0].url)
    try install(
      #"""
      grep -q '公开摘要' input.txt
      cat > result.json <<'JSON'
      {"items":[
        {"index":2,"kind":"经验分享","reason":"描述游戏经历","draft":"不应保留"},
        {"index":0,"kind":"明确需求","reason":"询问价格","draft":"你是想了解哪个段位区间的费用？"},
        {"index":1,"kind":"同行广告","reason":"主动提供服务","draft":""},
        {"index":3,"kind":"无关内容","reason":"讨论手机壳","draft":""},
        {"index":4,"kind":"信息不足","reason":"只有简称","draft":""}]}
      JSON
      """#)
    store.analyzePending()
    try await wait(store)
    precondition(
      store.pendingCount == 0 && store.entries.count == 7 && store.count(.reply) == 1
        && store.count(.watch) == 1 && store.count(.skip) == 5, store.info)
    precondition(
      store.entries.filter { !$0.draft.isEmpty }.count == 1 && store.entries[0].draft.contains("段位")
    )
    precondition(store.pendingComments.items.map(\.id) == [store.entries[0].id])
    print("All results, keyword deduplication, intent routing, privacy and scoped drafts passed.")
    store.selectProduct(frames)
    precondition(
      store.entries.map(\.id) == [glassesID] && store.raw == "不得外发"
        && store.plans[.red]?.terms == [frames])
    store.selectProduct(game)
    store.raw = "找代练能先问下价格吗？"
    try install(
      #"""
      echo '{"items":[{"index":0,"kind":"明确需求","reason":"重复","draft":"不应采用的答复"},{"index":0,"kind":"明确需求","reason":"重复","draft":"不应采用的答复"}]}' > result.json
      """#)
    store.run()
    try await wait(store)
    precondition(store.pendingCount == 1 && store.count(.reply) == 1 && store.entries.count == 8)
    try install("exit 1")
    store.analyzePending()
    try await wait(store)
    precondition(store.pendingCount == 1 && store.searchStatus.contains("未完成"))
    try install("exec /bin/sleep 10")
    let request = CodexQuery(program: cli.path, apiKey: nil, site: .red, topic: game)
    do {
      _ = try request.analyze(store.entries.filter(\.needsAnalysis), timeout: 0.25)
      fatalError("Expected analysis timeout")
    } catch CLIProblem.analysisTimeout {}
    store.analyzePending()
    try await Task.sleep(for: .milliseconds(200))
    precondition(store.batchStarted != nil)
    store.selectProduct(frames)
    try await Task.sleep(for: .milliseconds(300))
    precondition(store.batchStarted == nil)
    precondition(!store.working && store.entries.map(\.id) == [glassesID])
    store.selectProduct(game)
    try install(
      #"""
      echo '{"items":[{"index":0,"kind":"明确需求","reason":"希望询价","draft":"加我私信了解更多吧"}]}' > result.json
      """#)
    store.analyzePending()
    try await wait(store)
    precondition(
      store.count(.reply) == 1 && store.pendingCount == 0
        && store.entries.first { $0.origin == .comment }?.draft == "")
    store.clearWorkspace()
    precondition(store.entries.isEmpty && store.products.isEmpty && store.topic.isEmpty)
    print(
      "Manual imports, duplicate decisions, CLI errors, cancellation, retry and cleanup passed.")
  }
}
