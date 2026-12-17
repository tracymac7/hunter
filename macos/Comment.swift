import Foundation
import WebKit

enum CommentResult: Equatable {
  case published, uncertain
  case skipped(String)
  case stopped(String)
  var message: String {
    switch self {
    case .published: return "已在原帖核实发布，已移至「已处理」。"
    case .uncertain: return "尚未核实发送结果。请查看原帖，避免重复发送。"
    case .skipped(let reason), .stopped(let reason): return reason
    }
  }
  var locked: Bool {
    self == .published || self == .uncertain
  }
}

extension Entry {
  var commentTarget: String? {
    guard site == .red, let url, url.host == site.startPage.host,
      site.source(url.absoluteString) == url
    else { return nil }
    let source = line.trim.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    return url.lastPathComponent + "|" + (origin == .post ? "" : source)
  }
}

// Freeze targets and edited drafts at the time of the click. Never extend a running batch.
struct CommentBatch {
  let items: [Entry]
  var index = 0
  var published = 0
  var skipped = 0
  var account = ""
  var stopAfterCurrent = false

  init(entries: [Entry], results: [UUID: CommentResult]) {
    var targets = Set(
      entries.compactMap { results[$0.id]?.locked == true ? $0.commentTarget : nil })
    items = entries.filter { item in
      guard item.stage == .reply, !item.line.trim.isEmpty, !item.draft.trim.isEmpty,
        let target = item.commentTarget
      else { return false }
      return targets.insert(target).inserted
    }
  }

  var description: String {
    let posts = items.filter { $0.origin == .post }.count
    return "小红书 · 评论 \(posts) 篇笔记，回复 \(items.count - posts) 条评论"
  }

  var hasRepeatedDrafts: Bool {
    Set(items.map { $0.draft.trim }).count < items.count
  }
}

// One job, one exact destination. Use a separate view of the
// same session so an in-progress search or a user's open draft is never edited.
@MainActor final class CommentJob {
  let entry: Entry
  let page: PlatformPage
  let url: URL
  private(set) var dispatched = false
  private(set) var account = ""
  private var task: Task<Void, Never>?

  init?(entry: Entry, source: PlatformPage) {
    guard let link = entry.url, entry.commentTarget != nil, entry.site == source.site,
      !source.clearing, entry.stage == .reply, !entry.draft.trim.isEmpty, !entry.line.trim.isEmpty
    else { return nil }
    self.entry = entry
    url = source.originalLink(for: link)
    page = PlatformPage(entry.site, dataStore: source.dataStore)
    page.web.frame = CGRect(x: 0, y: 0, width: 1140, height: 720)
  }

  func cancel() {
    task?.cancel()
    page.web.stopLoading()
  }

  func start(in store: Store, load: @escaping @MainActor (CommentJob) -> Void) {
    guard task == nil else { return }
    account = store.commentBatch?.account ?? ""
    task = Task { [weak store, weak self] in
      guard let self, let store else { return }
      let result = await self.run(
        load: { load(self) },
        current: {
          store.commentJob === self && store.destination == .review && store.stage == .reply
            && store.entries.contains {
              $0.id == self.entry.id && $0.stage == .reply
                && $0.draft == self.entry.draft
            }
        },
        progress: { store.info = $0 })
      store.finishComment(self, result: result)
    }
  }

  // The load closure also lets tests serve a network-isolated WebKit document.
  func run(load: () -> Void, current: () -> Bool, progress: (String) -> Void) async -> CommentResult
  {
    guard !dispatched, current(), !Task.isCancelled else { return .stopped("未发送。") }
    let clock = ContinuousClock()
    var deadline = clock.now + .seconds(20)
    var step = "prepare"
    var target = ""
    var failure = CommentResult.stopped("未能打开对应笔记，请检查链接和登录状态。")
    progress("正在核对小红书原帖…")
    load()
    do {
      while clock.now < deadline {
        try await Task.sleep(for: .milliseconds(350))
        guard current(), !page.clearing else { throw CancellationError() }
        if let notice = page.notice {
          failure = .stopped(notice)
          break
        }
        let view = page.web
        guard !view.isLoading, let active = view.url else { continue }
        guard entry.site.allows(active), active.host == url.host else {
          failure = .stopped("页面已离开小红书，未发送。")
          break
        }
        if step == "send" {
          // An exception or navigation after this point may mean the click reached the site.
          // Never replay the send step, even on timeout or cancellation.
          dispatched = true
          progress("正在等待平台确认，请勿重复发送。")
        }
        let response = try await view.callAsyncJavaScript(
          Self.script,
          arguments: [
            "step": step, "note": url.lastPathComponent, "text": entry.draft.trim,
            "source": entry.line.trim, "reply": entry.origin != .post, "target": target,
            "account": account,
          ], in: nil, contentWorld: .defaultClient)
        try Task.checkCancellation()
        guard current(), view === page.web, let result = response as? [String],
          let state = result.first
        else { break }
        if step == "send" && ["blocked", "wait", "skip", "waitItem"].contains(state) {
          dispatched = false
          let message = result.last ?? "未发送。"
          return state == "skip" || state == "waitItem" ? .skipped(message) : .stopped(message)
        }
        switch state {
        case "blocked": return dispatched ? .uncertain : .stopped(result.last ?? "未发送。")
        case "skip": return dispatched ? .uncertain : .skipped(result.last ?? "未发送。")
        case "wait", "waitItem":
          if result.count > 1 {
            failure = state == "waitItem" ? .skipped(result[1]) : .stopped(result[1])
          }
        case "picked":
          guard result.count == 3 else { return .stopped("无法核对账号，未发送。") }
          target = result[1]
          account = result[2]
          step = "fill"
          progress("正在核对回复对象和草稿…")
        case "filled": step = "ready"
        case "ready":
          guard !dispatched else { return .uncertain }
          step = "send"
        case "clicked":
          step = "receipt"
          deadline = clock.now + .seconds(9)
        case "seen":
          if step == "verify" { return .published }
          guard step == "receipt" else { return .uncertain }
          progress("已提交，正在重新打开原帖核对评论…")
          step = "verify"
          deadline = clock.now + .seconds(14)
          load()
        default: return dispatched ? .uncertain : .stopped("无法核实评论区，未发送。")
        }
      }
    } catch { failure = .stopped("评论操作已中止，未发送。") }
    return dispatched ? .uncertain : failure
  }

  // Only inspect the current official note and the selected, visible comment.
  // User text is passed as data. Never send by pressing Return or clicking a generic button.
  private static let script = #"""
    const stop = reason => ["blocked",reason], wait = reason => ["wait",reason];
    const skip = reason => ["skip",reason], waitItem = reason => ["waitItem",reason];
    const norm = s => (s || "").replace(/\s+/g," ").trim();
    const value = e => norm(e?.innerText);
    const visible = e => e && e.getClientRects().length && getComputedStyle(e).visibility !== "hidden"
      && !e.closest('[hidden],[aria-hidden="true"]');
    const all = (s,r=document) => [...r.querySelectorAll(s)].filter(visible);
    const one = (s,r) => {const a=all(s,r); return a.length===1 ? a[0] : null};
    if(location.origin !== "https://www.xiaohongshu.com") return stop("平台地址不匹配，未发送。");
    if(all('.login-modal,.login-container,#captcha_container,#captcha-verify-container-main-page,.captcha-verify-container,iframe[src*="captcha"],iframe[src*="/verify/"],[data-e2e=captcha]').length ||
       /^\/(captcha|verify|login|website-login)/.test(location.pathname))
      return stop("需要登录或验证，请在小红书账号设置中完成后再试。");
    const path=location.pathname.match(/^\/(?:explore|search_result|discovery\/item)\/([a-z0-9]{12,36})\/?$/i);
    if(!path || path[1]!==note) return skip("作品链接已变化，未发送。");
    const root=one("#noteContainer");
    if(!root) return wait("没有找到原帖，可能已被删除或限制访问。");
    const me=document.querySelector('.side-bar a[href*="/user/profile/"]');
    if(!me || me.origin!==location.origin) return wait("请先在「账号设置」确认小红书登录。");
    if(account && account!==me.pathname) return stop("当前小红书账号已变化，未发送。");
    const rows=all('.comments-container .comment-item',root);
    const body=r=>value(one('.content .note-text',r));
    const own=r=>r.querySelector('.author a.name')?.pathname===me.pathname;
    let row=null;
    if(reply) {
      const matches=rows.filter(r=>body(r)===norm(source));
      if(matches.length>1) return skip("有多条相同评论，无法确定回复对象，未发送。");
      row=matches[0];
      if(!row?.id) return waitItem("未找到唯一的原评论，未发送。请打开原帖核对楼层。");
      if(target && row.id!==target) return skip("原评论已变化，未发送。");
    } else {
      const title=value(one("#detail-title",root)), desc=value(one("#detail-desc",root));
      if(!title && !desc) return waitItem("没有找到笔记正文，未发送。");
      if(![title,desc].includes(norm(source))) return skip("原帖与队列文字不一致，请打开原帖核对。");
    }
    const same=rows.filter(r=>body(r)===norm(text) && own(r));
    if(step==="receipt" || step==="verify") {
      const found=same.some(r=>reply ? r!==row && !!row.closest('.parent-comment')?.contains(r)
        : !r.closest('.reply-container,.sub-comment-container'));
      return found ? ["seen"] : wait("正在核对结果");
    }
    if(same.length) return skip("此账号已经发布过相同评论，本次未发送。");
    const bar=one('.engage-bar-container',root);
    const field=bar && one('#content-textarea[contenteditable=true]',bar);
    const button=bar && one('button.btn.submit',bar);
    if(!field || !button || !field.isContentEditable)
      return waitItem("未找到可用的评论框，请检查是否允许评论。");
    const context=one('.reply-content',bar);
    if(step==="prepare") {
      if(value(field) || context) return skip("评论区已有草稿或回复对象，未覆盖。");
      if(reply){
        const action=one('.interactions .reply',row);
        if(!action) return skip("未找到该楼层的回复入口。");
        action.click();
      }
      return ["picked",row?.id||"",me.pathname];
    }
    if(reply) {
      const name=value(one(".author .name",row));
      if(!context || !name) return waitItem("无法核对回复对象，未发送。");
      const quoted=value(one(".content",context));
      const matches=quoted===norm(source) ||
        (row.querySelector(".comment-picture img") && quoted===norm(source)+"[图片]");
      if(value(one(".reply",context))!=="回复 "+name || !matches)
        return skip("平台显示的回复对象或原话不匹配，未发送。");
    } else if(context) return skip("回复对象发生变化，未发送。");
    if(step==="fill") {
      if(value(field)) return skip("已有评论草稿，未覆盖。");
      field.click();
      field.focus();
      if(!document.execCommand("insertText",false,text) && !value(field)){
        field.textContent=text;
        field.dispatchEvent(new InputEvent("input",{bubbles:true,inputType:"insertText",data:text}));
      }
      return ["filled"];
    }
    if(field.innerText.trim()!==text) return stop("评论框与草稿不一致，未发送。");
    if(button.disabled || button.getAttribute('aria-disabled')==='true' ||
        button.classList.contains('gray') || norm(button.textContent)!=="发送")
      return wait("平台未启用发送按钮，请检查草稿或账号状态。");
    if(step==="ready") return ["ready"];
    if(step!=="send") return stop("已停止。");
    button.click();
    return ["clicked"];
    """#
}
