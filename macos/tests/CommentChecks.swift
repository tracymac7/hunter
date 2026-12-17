import AppKit
import SwiftUI
import WebKit

// Real WebKit, network-isolated HTML. No user accounts, clipboard writes or public submissions.
@main struct CommentChecks {
  static let url = URL(string: "https://www.xiaohongshu.com/explore/0123456789abcdef01234567")!
  static let draft = "您要找的是同款，还是相同尺寸？ ' <b> & \""
  enum Scenario: CaseIterable {
    case post, reply, wrongPost, changedTitle, verification, guest, ambiguous, occupied, duplicate
    case cancelled, lostConfirmation, imageReply, wrongName, wrongImage, accountSwitch, edited
    var replies: Bool {
      [.reply, .ambiguous, .imageReply, .wrongName, .wrongImage].contains(self)
    }
  }

  @MainActor static func main() {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    Task { @MainActor in
      do {
        let clipboard = NSPasteboard.general.changeCount
        checkQueue()
        for scenario in Scenario.allCases { try await check(scenario) }
        precondition(NSPasteboard.general.changeCount == clipboard)
        print("Comment checks passed without network or clipboard changes.")
        for scenario in BatchScenario.allCases { try await checkBatch(scenario) }
        exit(0)
      } catch {
        print("Comment checks failed", error)
        exit(1)
      }
    }
    NSApp.run()
  }

  // Cancel each task synchronously on the main actor before it can navigate.
  @MainActor static func checkQueue() {
    let store = Store(persistent: false)
    store.destination = .review
    func makeEntry(_ line: String) -> Entry {
      Entry(
        site: .red, origin: .post, url: url, line: line, reason: "", topic: .style, rank: 1,
        stage: .reply, draft: draft)
    }
    let first = makeEntry("标题")
    let other = makeEntry("同一笔记的正文")
    store.entries = [first, other]
    store.publish(first.id)
    let cancelled = store.commentJob!
    store.publish(other.id)
    precondition(store.commentJob === cancelled)
    store.stopComment()
    precondition(store.commentJob == nil && store.count(.reply) == 2)
    store.publish(first.id)
    let next = store.commentJob!
    next.cancel()
    store.finishComment(cancelled, result: .published)
    precondition(store.commentJob === next && store.count(.done) == 0)
    store.finishComment(next, result: .uncertain)
    store.publish(other.id)
    precondition(store.commentJob == nil && store.entries[0].draft == draft)
    store.clearWorkspace()
    precondition(store.commentResults.isEmpty)
    print("Queue locks, cancellation, late completion and cleanup passed.")
  }

  enum BatchScenario: CaseIterable {
    case mixed, login, newAccount, uncertain, stopBefore, stopAfter, changedDraft
  }

  @MainActor static func checkBatch(_ scenario: BatchScenario) async throws {
    func entry(_ number: Int, _ origin: Origin = .post, site: Site = .red, stage: Stage = .reply)
      -> Entry
    {
      let link =
        number == 0
        ? nil
        : url.deletingLastPathComponent().appendingPathComponent(String(format: "%024d", number))
      return Entry(
        site: site, origin: origin, url: link, line: origin == .post ? "想找同款镜架" : "怎么选镜架？",
        reason: "", topic: .style, rank: 1, stage: stage, draft: draft)
    }
    let first = entry(1)
    let second = entry(2, .comment)
    let third = entry(3)
    var empty = entry(4)
    empty.draft = "   "
    var opened = [UUID]()
    var submitted = [UUID]()
    let store = Store(persistent: false) { job in
      let id = job.entry.id
      if job.dispatched { submitted.append(id) } else { opened.append(id) }
      var page: Scenario = job.entry.origin == .post ? .post : .reply
      if scenario == .mixed && id == first.id { page = .changedTitle }
      if scenario == .login || (scenario == .uncertain && job.dispatched) { page = .verification }
      var html = fixture(page, reloaded: job.dispatched)
      if scenario == .newAccount && id != first.id {
        html = html.replacingOccurrences(of: "/user/profile/myself", with: "/user/profile/another")
      }
      job.page.web.loadHTMLString(html, baseURL: job.url)
    }
    let window = NSWindow(
      contentRect: NSRect(x: -3000, y: 0, width: 1120, height: 740), styleMask: [.borderless],
      backing: .buffered, defer: false)
    store.destination = .review
    store.entries = [
      first, entry(1), second, third, empty, entry(0), entry(5, site: .dy), entry(6, stage: .watch),
      entry(7, stage: .skip),
    ]
    window.contentView = NSHostingView(rootView: Desk(s: store))
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    let plan = store.pendingComments
    precondition(plan.items.map(\.id) == [first.id, second.id, third.id] && plan.hasRepeatedDrafts)
    store.publishAll()
    let current = store.commentJob!
    store.publishAll()
    precondition(store.commentJob === current)
    store.entries.append(entry(8))
    if scenario == .changedDraft { store.entries[2].draft = "后来编辑的文字" }
    if scenario == .stopBefore { store.stopBatch() }
    for _ in 0..<400 {
      if store.commentJob == nil { break }
      if scenario == .stopAfter && current.dispatched
        && store.commentBatch?.stopAfterCurrent == false
      {
        store.stopBatch()
      }
      try await Task.sleep(for: .milliseconds(50))
    }
    precondition(store.commentJob == nil && store.commentBatch == nil, store.info)
    switch scenario {
    case .mixed:
      precondition(
        opened == [first.id, second.id, third.id] && submitted == [second.id, third.id], store.info)
      precondition(store.count(.done) == 2 && store.info.contains("跳过 1"))
    case .login:
      precondition(opened == [first.id] && submitted.isEmpty && store.info.contains("验证"))
    case .stopBefore:
      precondition(opened.isEmpty && submitted.isEmpty && store.count(.done) == 0)
    case .uncertain:
      precondition(
        opened == [first.id] && submitted == [first.id]
          && store.commentResults[first.id] == .uncertain)
      precondition(store.pendingComments.items.first?.id == second.id)
    case .newAccount:
      precondition(
        opened == [first.id, second.id] && submitted == [first.id] && store.info.contains("账号已变化"))
    case .stopAfter, .changedDraft:
      precondition(
        opened == [first.id] && submitted == [first.id] && store.count(.done) == 1
          && store.info.contains("已停止"))
    }
    print("Batch", scenario, store.info)
  }

  @MainActor static func check(_ scenario: Scenario) async throws {
    let store = Store(persistent: false)
    let reply = scenario.replies
    let entry = Entry(
      site: .red, origin: reply ? .comment : .post, url: url, line: reply ? "怎么选镜架？" : "想找同款镜架",
      reason: "", topic: .style, rank: 1, stage: .reply, draft: draft)
    store.entries = [entry]
    let job = CommentJob(entry: entry, source: store.page)!
    let web = job.page.web
    let window = NSWindow(
      contentRect: NSRect(x: -3000, y: 0, width: 1140, height: 720),
      styleMask: [.borderless], backing: .buffered, defer: false)
    window.contentView = web
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    var loads = 0
    let result = await job.run(
      load: {
        loads += 1
        web.loadHTMLString(
          fixture(scenario, reloaded: loads > 1),
          baseURL: scenario == .wrongPost
            ? url.deletingLastPathComponent().appendingPathComponent("aaaaaaaaaaaaaaaaaaaa") : url)
      },
      current: { scenario != .cancelled || loads == 0 }, progress: { _ in })
    let submissions = try await web.evaluateJavaScript("window.name || ''") as? String
    switch scenario {
    case .post, .reply, .imageReply, .lostConfirmation:
      precondition(
        job.dispatched && loads == 2 && submissions == (reply ? "reply" : "post"),
        "\(scenario) \(result)")
      precondition(result == (scenario == .lostConfirmation ? .uncertain : .published))
      let again = await job.run(
        load: { fatalError("duplicate send") }, current: { true }, progress: { _ in })
      precondition(again != .published)
    default:
      precondition(
        !job.dispatched && !result.locked && submissions != "post" && submissions != "reply",
        "\(scenario) \(result)")
    }
    print(scenario, result)
  }

  static func fixture(_ scenario: Scenario, reloaded: Bool) -> String {
    let parent = """
      <div class="comment-item" id="comment-1">
        <div class="author"><a class="name" href="/user/profile/other">访客</a></div>
        <div class="content"><span class="note-text">怎么选镜架？</span></div>
        \(scenario == .imageReply ? "<div class='comment-picture'><img></div>" : "")
        <div class="interactions"><button class="reply">回复</button></div>
      </div>
      """
    let hasReceipt = (reloaded && scenario != .lostConfirmation) || scenario == .duplicate
    return """
      <!doctype html><meta charset="utf-8">
      <meta http-equiv="Content-Security-Policy" content="default-src 'none';script-src 'unsafe-inline'">
      <aside class="side-bar"><a href="/user/profile/myself">我</a></aside>
      \(scenario == .guest ? "<div class='login-modal'>登录</div>" : "")
      \(scenario == .verification ? "<div id='captcha_container'>验证</div>" : "")
      <article id="noteContainer">
        <h1 id="detail-title">\(scenario == .changedTitle ? "其他标题" : "想找同款镜架")</h1>
        <section class="comments-container">
          <div class="parent-comment">\(parent)<div class="reply-container"></div></div>
          \(scenario == .ambiguous ? parent : "")
        </section>
        <div class="engage-bar-container">
          <p contenteditable="true" id="content-textarea">\(scenario == .occupied ? "未发草稿" : "")</p>
          <button disabled class="btn submit"> 发送 </button>
        </div>
      </article>
      <script>
      const field = document.querySelector('#content-textarea'), button = document.querySelector('.submit');
      const draft = "您要找的是同款，还是相同尺寸？ ' <b> & \\"";
      const isReply = \(scenario.replies);
      let selected = false;
      document.querySelector('.reply').onclick = () => {
        selected = true;
        field.insertAdjacentHTML('beforebegin','<div class="reply-content"><div class="reply">回复 \(scenario == .wrongName ? "访客二" : "访客")</div><span class="content">怎么选镜架？\(scenario == .imageReply || scenario == .wrongImage ? "[图片]" : "")</span></div>');
      };
      field.addEventListener('input',()=>{
        button.disabled=field.innerText.trim()!==draft;
        if(\(scenario == .accountSwitch)) document.querySelector(".side-bar a").href="/user/profile/another";
        if(\(scenario == .edited)) field.textContent="unexpected";
      });
      function show(){
        const row=document.createElement("div");
        row.className="comment-item";
        row.innerHTML='<div class="author"><a class="name" href="/user/profile/myself">我</a></div><div class="content"><span class="note-text"></span></div>';
        row.querySelector(".note-text").textContent=draft;
        document.querySelector(isReply?".reply-container":".comments-container").append(row);
      }
      button.onclick=()=>{window.name+=selected?"reply":"post";show()};
      if(\(hasReceipt))show();
      </script>
      """
  }
}
