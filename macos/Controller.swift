import AppKit
import SwiftUI

let accent = Color(red: 0.005, green: 0.39, blue: 0.33)
let cream = Color(red: 0.965, green: 0.97, blue: 0.953)
let ink = Color(red: 0.06, green: 0.19, blue: 0.18)
let terms = [
  "眼镜夹头 求推荐", "大头 加宽镜框 哪里买", "眼镜总宽 155mm", "镜框停产 找不到同款", "按旧框尺寸定做镜架", "镜架下滑 鼻托怎么办", "小脸 哪里配镜框",
  "镜腿太短 能加长吗", "镜框按图定制",
]
let samples = """
  想定制一副155mm宽的镜框，预算800元，能做吗？
  原来的眼镜框停产了，有没有办法按照之前的尺寸再做一副？
  眼镜一直往下滑，是鼻托的问题吗？
  大头戴什么镜框才合适？镜架总宽怎么量，有教程吗？
  我戴这副眼镜老是夹头。
  镜架断了，后来已经配好了，谢谢。
  厂家直销加宽镜架，欢迎咨询！
  眼镜好漂亮，收藏了。
  """
func copyText(_ value: String) {
  NSPasteboard.general.clearContents()
  NSPasteboard.general.setString(value, forType: .string)
}
@MainActor final class Store: ObservableObject {
  @Published var site: Site = .red
  @Published var origin: Origin = .comment
  @Published var searchWord = terms[0]
  @Published var raw = ""
  @Published var link = ""
  @Published var stage: Stage = .reply
  @Published var entries: [Entry] = []
  @Published private(set) var commentJob: CommentJob?
  @Published private(set) var commentBatch: CommentBatch?
  @Published private(set) var commentResults: [UUID: CommentResult] = [:]
  @Published var info = "粘贴文字或识别截图，仅在本机处理。"
  @Published var busy = false
  let engine = Engine()
  enum Destination: String, CaseIterable, Identifiable {
    case web = "站内浏览"
    case review = "答疑队列"
    var id: String { rawValue }
  }
  @Published var destination: Destination = .web
  @Published var configuring = false
  @Published var capturing = false
  @Published var apiMode = false
  @Published var apiKey = ""
  @Published var executable = CodexQuery.preferredProgram
  @Published var topic = "眼镜夹头，想找能按尺寸定制的镜架"
  @Published var plans: [Site: SearchPlan] = [:]
  @Published var searchStatus = ""
  @Published private(set) var searching = false
  @Published private(set) var retryTerms: [String] = []
  private var stationTask: Task<Void, Never>?
  private var activeSearch: Task<SearchPlan, Error>?
  private var searchTicket = UUID()
  private var pages: [Site: PlatformPage] = [:]
  private let persistent: Bool
  private let loadComment: @MainActor (CommentJob) -> Void
  init(
    persistent: Bool = true,
    loadComment: @escaping @MainActor (CommentJob) -> Void = { $0.page.open($0.url) }
  ) {
    self.persistent = persistent
    self.loadComment = loadComment
  }
  private struct ImportDraft {
    var raw = "", link = "", searchWord = terms[0]
    var origin = Origin.comment
  }
  private var imports: [Site: ImportDraft] = [:]
  var page: PlatformPage {
    platformPage(for: site)
  }
  private func platformPage(for platform: Site) -> PlatformPage {
    if let p = pages[platform] { return p }
    let p = PlatformPage(platform, persistent: persistent)
    pages[platform] = p
    return p
  }
  var pendingComments: CommentBatch {
    CommentBatch(entries: entries, results: commentResults)
  }
  private var canPublish: Bool {
    destination == .review && stage == .reply && !busy && !searching && commentJob == nil
  }
  func publish(_ id: UUID) {
    guard canPublish, commentBatch == nil,
      let item = entries.first(where: { $0.id == id }), let target = item.commentTarget
    else { return }
    guard
      !entries.contains(where: {
        $0.commentTarget == target && commentResults[$0.id]?.locked == true
      })
    else {
      info = "此目标已有提交记录，请先核对原帖。"
      return
    }
    if !startComment(item) { info = "请检查小红书账号状态和草稿，未发送。" }
  }
  private func startComment(_ item: Entry) -> Bool {
    guard let job = CommentJob(entry: item, source: platformPage(for: item.site)) else {
      return false
    }
    commentResults[item.id] = nil
    commentJob = job
    info = "正在核对小红书原帖…"
    job.start(in: self, load: loadComment)
    return true
  }

  func publishAll() {
    guard canPublish, commentBatch == nil else { return }
    let batch = pendingComments
    guard !batch.items.isEmpty else { return }
    continueBatch(batch)
  }

  private func continueBatch(_ batch: CommentBatch) {
    guard batch.index < batch.items.count else {
      endBatch(batch)
      return
    }
    let next = batch.items[batch.index]
    guard canPublish,
      entries.contains(where: {
        $0.id == next.id && $0.stage == .reply && $0.draft == next.draft
      })
    else {
      endBatch(batch, reason: "队列或草稿已变化。")
      return
    }
    commentBatch = batch
    if !startComment(next) { endBatch(batch, reason: "请检查小红书账号状态。") }
  }

  private func endBatch(_ batch: CommentBatch, reason: String? = nil) {
    commentBatch = nil
    let status = reason == nil ? "本批完成" : "本批已停止"
    info = "\(status) · 已核实 \(batch.published) 条，跳过 \(batch.skipped) 条。" + (reason ?? "")
  }

  func finishComment(_ job: CommentJob, result: CommentResult) {
    guard commentJob === job else { return }
    commentJob = nil
    guard let index = entries.firstIndex(where: { $0.id == job.entry.id }) else {
      if let batch = commentBatch { endBatch(batch, reason: "队列已变化。") }
      return
    }
    commentResults[job.entry.id] = result
    if result == .published { entries[index].stage = .done }
    guard var batch = commentBatch else {
      info = result.message
      return
    }
    switch result {
    case .published: batch.published += 1
    case .skipped: batch.skipped += 1
    case .stopped, .uncertain:
      endBatch(batch, reason: result.message)
      return
    }
    if batch.stopAfterCurrent {
      endBatch(batch, reason: "已取消后续评论。")
      return
    }
    batch.account = job.account
    batch.index += 1
    continueBatch(batch)
  }

  func stopBatch() {
    guard commentBatch != nil, let job = commentJob else { return }
    if job.dispatched {
      commentBatch?.stopAfterCurrent = true
    } else {
      stopComment()
    }
  }
  func stopComment() {
    guard let job = commentJob else { return }
    job.cancel()
    finishComment(job, result: job.dispatched ? .uncertain : .stopped("已取消，未发送。"))
  }
  func switchPlatform(_ value: Site) {
    if value != site {
      cancelSearch()
      if let current = pages[site] { current.web.pauseAllMediaPlayback(completionHandler: nil) }
      imports[site] = ImportDraft(raw: raw, link: link, searchWord: searchWord, origin: origin)
      let next = imports.removeValue(forKey: value) ?? ImportDraft()
      raw = next.raw
      link = next.link
      searchWord = next.searchWord
      origin = next.origin
      showingSite = false
      site = value
      searchStatus = ""
    }
    capturing = false
    destination = .web
  }
  func browse(_ url: URL, on platform: Site) {
    cancelSearch()
    switchPlatform(platform)
    showingSite = true
    page.open(page.originalLink(for: url))
  }
  @Published private(set) var showingSite = false
  @Published private(set) var accountOnly = false
  private enum Intent {
    case settings, research
    case terms([String])
  }
  private var retryIntent: Intent?

  func showPlatform() {
    guard !searching, !page.clearing else { return }
    capturing = false
    showingSite = true
    if !page.didOpen { page.open(site.startPage) }
  }
  func returnToDashboard() {
    capturing = false
    showingSite = false
    page.web.pauseAllMediaPlayback(completionHandler: nil)
  }
  func configureAccount() {
    guard site == .red, !searching else { return }
    prepare(.settings)
  }
  func retryAccount() {
    guard site == .red, !searching else { return }
    prepare(retryIntent ?? .settings)
  }
  func research() { prepare(.research) }
  func openSearch(_ term: String) { runTerms([term]) }
  func runTerms(_ terms: [String]) { prepare(.terms(terms)) }

  private func prepare(_ intent: Intent) {
    guard !page.clearing, !busy else { return }
    cancelSearch()
    switchPlatform(site)
    showingSite = false
    let selected = page
    let ticket = searchTicket
    func start() {
      switch intent {
      case .settings:
        searchStatus = "小红书已登录，可以开始搜索。"
      case .research: startResearch()
      case .terms(let words): startTerms(words)
      }
    }
    guard site == .red else {
      start()
      return
    }
    if case .settings = intent { accountOnly = true }
    searching = true
    searchStatus = "正在检查小红书登录状态"
    stationTask = Task { [weak self] in
      guard let self, ticket == searchTicket else { return }
      do {
        try await selected.requireRedLogin { status in
          guard ticket == self.searchTicket else { return }
          if self.searchStatus != status { self.searchStatus = status }
        }
        guard ticket == searchTicket, selected === page, destination == .web, !Task.isCancelled
        else { return }
        stationTask = nil
        searching = false
        accountOnly = false
        start()
      } catch {
        guard ticket == searchTicket, selected === page, !Task.isCancelled else { return }
        let message = (error as? StationProblem)?.message ?? "小红书登录检查已中断。"
        selected.account = .failed(message)
        searchStatus = message
        retryIntent = intent
        searching = false
        accountOnly = false
        stationTask = nil
      }
    }
  }
  private func startTerms(_ terms: [String]) {
    guard !page.clearing else { return }
    var seen = Set<String>()
    let words = terms.map(\.trim).filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    guard !words.isEmpty else { return }
    cancelSearch()
    guard words.allSatisfy({ $0.count <= 100 && !$0.has(#"[\p{C}]|sk-|https?://|[0-9]{7}"#) })
    else {
      searchStatus = "搜索词限 100 字，请勿输入链接、密钥或个人信息。"
      return
    }
    switchPlatform(site)
    let selected = page
    let ticket = searchTicket
    searching = true
    searchStatus = "正在启动站内搜索…"
    stationTask = Task { [weak self] in
      guard let self, ticket == searchTicket else { return }
      defer {
        if ticket == searchTicket {
          searching = false
          stationTask = nil
        }
      }
      var added = 0
      var found = Set<String>()
      for (index, term) in words.enumerated() {
        guard ticket == searchTicket, destination == .web, page === selected else { return }
        searchWord = term
        let header = "\(index + 1)/\(words.count) · \(term)"
        do {
          let results = try await StationSearch.run(term: term, page: selected) { progress in
            guard self.searchTicket == ticket else { return }
            let message = "\(header)  ·  \(progress)"
            if self.searchStatus != message { self.searchStatus = message }
          }
          guard ticket == searchTicket, destination == .web, page === selected, !Task.isCancelled
          else { return }
          let unique = results.filter { found.insert($0.url.lastPathComponent).inserted }
          added += enqueueTitles(unique)
        } catch {
          guard ticket == searchTicket, !Task.isCancelled else { return }
          retryTerms = Array(words[index...])
          let problem = (error as? StationProblem)?.message ?? "搜索已中断。"
          if selected.site == .red && selected.account != .connected {
            selected.account = .failed(problem)
            retryIntent = .terms(retryTerms)
          }
          searchStatus = "\(header) · \(problem) 已新增 \(added) 条。"
          return
        }
      }
      searchStatus = "完成 \(words.count) 组搜索 · 读取 \(found.count) 个作品标题 · 新增 \(added) 条候选"
      if added > 0 {
        stage = count(.reply) > 0 ? .reply : .watch
      }
    }
  }
  private func enqueueTitles(_ hits: [PublicHit]) -> Int {
    var known = Set(
      entries.compactMap {
        $0.site == site && $0.origin == .post ? $0.url?.lastPathComponent : nil
      })
    var added = 0
    for hit in hits {
      guard let work = page.resultAddress(hit.url) else { continue }
      if !known.insert(work.lastPathComponent).inserted {
        page.rememberResult(hit.url)
        continue
      }
      guard let entry = engine.judge(hit.title, site: site, origin: .post, url: work),
        entry.stage == .reply || entry.stage == .watch
      else { continue }
      page.rememberResult(hit.url)
      entries.append(entry)
      added += 1
    }
    if added > 0 { entries.sort { $0.rank > $1.rank } }
    return added
  }
  func saveCurrentLink() {
    guard let current = page.web.url, let u = site.source(current.absoluteString) else {
      info = "请先打开作品详情，搜索页或登录页不能作为原帖。"
      return
    }
    page.rememberResult(u)
    link = (page.resultAddress(u) ?? u).absoluteString
    info = "已关联当前作品。筛选后可从答疑队列返回。"
  }
  func cancelSearch() {
    if searching {
      searchStatus = accountOnly ? "已取消账号配置。" : "搜索已停止，已筛选的候选仍保留在队列中。"
    } else if !retryTerms.isEmpty {
      searchStatus = ""
    }
    retryIntent = nil
    accountOnly = false
    if let current = pages[site], site == .red {
      current.loginAction = nil
      if current.account != .connected { current.account = .unknown }
    }
    stationTask?.cancel()
    stationTask = nil
    retryTerms = []
    searchTicket = UUID()
    activeSearch?.cancel()
    activeSearch = nil
    searching = false
  }
  private func startResearch() {
    guard !searching, !page.clearing else { return }
    retryTerms = []
    let request = CodexQuery(
      program: executable, apiKey: apiMode ? apiKey.trim : nil, site: site, topic: topic.trim)
    do { try request.validate() } catch {
      searchStatus = error.localizedDescription
      if let problem = error as? CLIProblem, problem == .key || problem == .executable {
        configuring = true
      }
      return
    }
    searchStatus = "Codex 正在检索公开网页并整理站内搜索词…"
    let ticket = UUID()
    let before = page.web.url
    searchTicket = ticket
    searching = true
    plans[site] = nil
    let task = Task.detached(priority: .userInitiated) { try request.run() }
    activeSearch = task
    Task { [weak self] in
      let result = await task.result
      guard let self, self.searchTicket == ticket else { return }
      self.searching = false
      self.activeSearch = nil
      switch result {
      case .success(let plan):
        self.plans[request.site] = plan
        self.searchStatus =
          plan.pages.isEmpty
          ? "已生成 \(plan.terms.count) 组词，未返回可打开的作品。"
          : "已生成 \(plan.terms.count) 组词和 \(plan.pages.count) 条候选链接。"
        if self.site == request.site, self.destination == .web, self.topic.trim == request.topic,
          !self.capturing, !self.configuring, !self.page.clearing, self.page.web.url == before
        {
          self.startTerms(plan.terms)
        }
      case .failure(let problem):
        self.searchStatus = (problem as? CLIProblem)?.rawValue ?? CLIProblem.request.rawValue
      }
    }
  }
  func capture(_ rect: CGRect) {
    guard !busy else { return }
    let source = page
    let previous = source.web.url
    if !raw.trim.isEmpty, let u = previous, let current = site.source(u.absoluteString),
      let saved = site.source(link), current.path != saved.path
    {
      info = "上一次导入的内容尚未处理，请先完成筛选再切换作品。"
      capturing = false
      return
    }
    busy = true
    capturing = false
    Task {
      let data = try? await source.snapshot(rect)
      busy = false
      guard let data, source === page, source.web.url == previous else {
        info = "框选失败，请扩大选区后再试。"
        return
      }
      if link.trim.isEmpty, let current = source.web.url,
        let u = site.source(current.absoluteString)
      {
        source.rememberResult(u)
        link = (source.resultAddress(u) ?? u).absoluteString
      }
      recognize(data)
    }
  }
  func clearWorkspace() {
    guard commentJob == nil else { return }
    commentResults.removeAll()
    cancelSearch()
    showingSite = false
    raw = ""
    link = ""
    entries = []
    pages[.red]?.forgetResults()
    plans = [:]
    stage = .reply
    searchStatus = ""
    capturing = false
    imports.removeAll()
    searchWord = terms[0]
    topic = ""
    info = "队列与搜索词已清空。登录数据单独管理。"
  }

  func count(_ s: Stage) -> Int { entries.filter { $0.stage == s }.count }
  func loadSamples() {
    link = ""
    origin = .comment
    raw = samples
    run()
  }
  func run() {
    let url = site.source(link)
    guard link.trim.isEmpty || url != nil else {
      info = "原帖地址需为当前平台的 HTTPS 链接，或留空。"
      return
    }
    let rows = raw.components(separatedBy: .newlines).map { $0.trim }.filter { !$0.isEmpty }
    guard !rows.isEmpty && rows.count <= 250 else {
      info = "每次处理 1 至 250 行，一行只保留一个人的完整问题。"
      return
    }
    var known = Set(entries.map { $0.key })
    var added = 0
    var dupes = 0
    var skipped = 0
    var first: Stage? = nil
    for line in rows {
      if !known.insert(Entry.key(site, url, line)).inserted {
        dupes += 1
        continue
      }
      guard let e = engine.judge(line, site: site, origin: origin, url: url) else {
        skipped += 1
        continue
      }
      if first == nil || e.stage == .reply || (e.stage == .watch && first == .skip) {
        first = e.stage
      }
      entries.append(e)
      added += 1
    }
    entries.sort { $0.rank > $1.rank }
    if let f = first { stage = f }
    capturing = false
    destination = .review
    raw = ""
    link = ""
    info = "新增 \(added) 条，去重 \(dupes) 条，跳过疑似敏感或长度异常文本 \(skipped) 条。"
  }
  func addText(_ text: String) {
    if !raw.isEmpty { raw += "\n" }
    raw += text
  }
  func recognize(_ data: Data) {
    guard !busy else { return }
    guard data.count < 60_000_000 else {
      info = "截图较大，请先裁掉无关区域。"
      return
    }
    let initialSite = site
    busy = true
    info = "正在本机识别截图文字…"
    Task {
      let output = await Task.detached { try? Engine.ocr(data) }.value
      busy = false
      guard initialSite == site else {
        info = "已切换平台，未追加识别结果。"
        return
      }
      guard let text = output, !text.trim.isEmpty else {
        info = "未识别到文字，请换清晰截图或粘贴文本。"
        return
      }
      addText(text)
      info = "请删除昵称和界面文字，合并同一评论的换行，再筛选。"
    }
  }
  func paste() {
    let pb = NSPasteboard.general
    if let d = pb.data(forType: .png) ?? pb.data(forType: .tiff) {
      recognize(d)
    } else if let t = pb.string(forType: .string) {
      addText(t)
      info = "已粘贴。请按一条发言一行整理。"
    } else {
      info = "剪贴板里没有图片或文字。"
    }
  }
  func choose() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
    panel.allowsMultipleSelection = false
    if panel.runModal() == .OK, let loc = panel.url, let d = try? Data(contentsOf: loc) {
      recognize(d)
    }
  }
}
struct Piece: View {
  @Binding var entry: Entry
  @ObservedObject var store: Store
  private var receipt: CommentResult? { store.commentResults[entry.id] }
  private var locked: Bool { receipt?.locked == true }
  private var guide: Binding<Bool> {
    Binding(
      get: { entry.draft.contains(entry.guideText) },
      set: { on in
        let extra = entry.guideText
        if on && !entry.draft.contains(extra) {
          entry.draft += extra
        } else if !on {
          entry.draft = entry.draft.replacingOccurrences(of: extra, with: "")
        }
      })
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text(entry.topic?.rawValue ?? "其他").font(.system(size: 12, weight: .bold)).foregroundStyle(
          accent
        ).padding(.horizontal, 8).padding(.vertical, 4).background(accent.opacity(0.09))
          .cornerRadius(5)
        Text(entry.site.rawValue + " · " + entry.origin.rawValue).foregroundStyle(.secondary)
        Spacer()
        Text(entry.reason).font(.callout).foregroundStyle(.secondary).lineLimit(1)
      }
      Text(entry.line).font(.system(size: 15, weight: .medium)).textSelection(.enabled).fixedSize(
        horizontal: false, vertical: true)
      if entry.stage == .reply {
        TextField("写下你确认过的答复", text: $entry.draft, axis: .vertical).lineLimit(2...7).textFieldStyle(
          .plain
        ).font(.body).lineSpacing(4).padding(10).background(cream).cornerRadius(7)
          .disabled(locked)
        if let t = entry.topic, entry.canMentionGuide {
          Toggle("确认可回应资料请求，我做定制且主页有《" + t.guide + "》", isOn: guide).font(.callout)
            .disabled(locked)

        }
        Text(
          entry.commentTarget != nil
            ? (entry.origin == .post ? "点击即用当前小红书账号公开评论这篇笔记。" : "点击即公开回复这条评论。找不到对应楼层时会停止。")
            : "请核对原帖和回复对象后再答复。"
        ).font(
          .callout
        ).foregroundStyle(.secondary)
      }
      if let receipt {
        Label(
          receipt.message,
          systemImage: receipt == .published ? "checkmark.circle.fill" : "exclamationmark.circle"
        )
        .font(.callout).foregroundStyle(receipt == .published ? accent : Color.orange)
      }
      HStack {
        if entry.stage == .reply && !locked {
          if entry.commentTarget != nil {
            Button {
              store.publish(entry.id)
            } label: {
              Label(entry.origin == .post ? "一键评论" : "一键回复", systemImage: "paperplane.fill")
            }.buttonStyle(.borderedProminent).tint(accent)
              .disabled(entry.draft.trim.isEmpty || store.busy || store.searching)
              .accessibilityIdentifier("publishComment")
          }
          Button(entry.url == nil ? "复制草稿" : "复制并打开原帖") {
            copyText(entry.draft)
            store.info = "草稿已复制。请在站内核对原文后手动答复。"
            if let u = entry.url {
              store.browse(u, on: entry.site)
            } else {
              store.switchPlatform(entry.site)
            }
          }.disabled(entry.draft.trim.isEmpty)
        } else if let u = entry.url {
          Button("打开原帖") { store.browse(u, on: entry.site) }
        }
        Spacer()
        if entry.stage != .skip && entry.stage != .done { Button("忽略") { entry.stage = .skip } }
        if entry.stage == .reply {
          Button("标为已处理") { entry.stage = .done }
        } else if !locked && (entry.stage == .watch || !entry.draft.isEmpty) {
          Button("转入待答疑") {
            entry.stage = .reply
            store.stage = .reply
          }
        }
      }.controlSize(.regular)
    }.padding(16).background(.white, in: RoundedRectangle(cornerRadius: 12))
      .overlay(RoundedRectangle(cornerRadius: 12).stroke(ink.opacity(0.09)))
  }
}
