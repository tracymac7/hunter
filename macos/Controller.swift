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
  @Published var searchWord = ""
  @Published var raw = ""
  @Published var link = ""
  @Published var stage: Stage = .reply
  @Published var focusedReply: UUID?
  @Published var entries: [Entry] = []
  @Published private(set) var commentJob: CommentJob?
  @Published private(set) var commentBatch: CommentBatch?
  @Published private(set) var commentResults: [UUID: CommentResult] = [:]
  @Published var info = "输入产品开始搜索。不同产品的结果与草稿分开保存。"
  @Published var busy = false
  let engine = Engine()
  enum Destination: String, CaseIterable, Identifiable {
    case web = "站内浏览"
    case results = "全部搜索结果"
    case review = "答疑队列"
    var id: String { rawValue }
  }
  @Published var destination: Destination = .web
  @Published var configuring = false
  @Published var capturing = false
  @Published var apiMode = false
  @Published var apiKey = ""
  @Published var executable = CodexQuery.preferredProgram
  @Published var topic = ""
  @Published private(set) var product = ""
  @Published var useAI = true
  @Published private(set) var analyzing = false
  @Published private(set) var batchStarted: Date?
  private var analysisWork: Task<Void, Never>?
  private var activeAnalysis: Task<[Int: LeadDecision], Error>?
  private var analysisTicket = UUID()
  var working: Bool { searching || analyzing }
  var editingProduct: Bool { product != topic.trim }
  var pendingCount: Int { entries.filter(\.needsAnalysis).count }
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
    var raw = "", link = "", searchWord = ""
    var origin = Origin.comment
  }
  private var imports: [Site: ImportDraft] = [:]
  private struct WorkspaceData {
    let entries: [Entry]
    let plans: [Site: SearchPlan]
    let inputs: [Site: ImportDraft]
    let stage: Stage
  }
  private var saved: [String: WorkspaceData] = [:]
  var products: [String] {
    (Array(saved.keys) + (product.isEmpty ? [] : [product])).sorted()
  }
  func selectProduct(_ name: String) {
    guard !busy, commentJob == nil else { return }
    let key = name.trim
    guard CodexQuery.validProduct(key) else {
      info = CLIProblem.topic.rawValue
      searchStatus = info
      return
    }
    topic = key
    guard key != product else { return }
    cancelSearch()
    if !product.isEmpty {
      imports[site] = ImportDraft(raw: raw, link: link, searchWord: searchWord, origin: origin)
      saved[product] = WorkspaceData(entries: entries, plans: plans, inputs: imports, stage: stage)
    }
    let next = saved.removeValue(forKey: key)
    if !product.isEmpty || next != nil {
      imports = next?.inputs ?? [:]
      let input = imports.removeValue(forKey: site) ?? ImportDraft()
      raw = input.raw
      link = input.link
      origin = input.origin
      searchWord = input.searchWord
    }
    product = key
    focusedReply = nil
    entries = next?.entries ?? []
    plans = next?.plans ?? [:]
    stage = next?.stage ?? .reply
    searchStatus = ""
    showingSite = false
    capturing = false
    destination = entries.isEmpty ? .web : .results
    info = "当前产品 · " + product
  }
  private var lockedTargets: Set<String> {
    let all = entries + saved.values.flatMap { $0.entries }
    return Set(all.compactMap { commentResults[$0.id]?.locked == true ? $0.commentTarget : nil })
  }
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
    CommentBatch(entries: editingProduct ? [] : entries, locked: lockedTargets)
  }
  private var canPublish: Bool {
    destination == .review && stage == .reply && !busy && !working && !editingProduct
      && commentJob == nil
  }
  func publish(_ id: UUID) {
    guard canPublish, commentBatch == nil,
      let item = entries.first(where: { $0.id == id }), let target = item.commentTarget
    else { return }
    guard !lockedTargets.contains(target) else {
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
    guard commentJob == nil else { return }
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
  func research() {
    guard !topic.trim.isEmpty, commentJob == nil, !busy else { return }
    selectProduct(topic)
    guard !editingProduct else { return }
    prepare(.research)
  }
  func openSearch(_ term: String) {
    guard !term.trim.isEmpty, !busy, commentJob == nil else { return }
    selectProduct(term)
    guard product == term.trim else { return }
    runTerms([term])
  }
  func runTerms(_ terms: [String]) { prepare(.terms(terms)) }

  private func prepare(_ intent: Intent) {
    guard !page.clearing, !busy, commentJob == nil else { return }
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
    guard !page.clearing, !editingProduct else { return }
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
          added += enqueueTitles(unique, term: term)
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
      let summary = "完成 \(words.count) 组搜索 · 读取 \(found.count) 个作品标题 · 新增 \(added) 条结果"
      searchStatus = summary
      if !entries.isEmpty {
        stage = count(.reply) > 0 ? .reply : .watch
        searching = false
        destination = .results
        info = summary
        if useAI { analyzePending(summary: summary) }
      }
    }
  }

  func enqueueTitles(_ hits: [PublicHit], term: String) -> Int {
    var known = Set(
      entries.compactMap {
        $0.site == site && $0.origin == .post ? $0.url?.lastPathComponent : nil
      })
    var added = 0
    for hit in hits {
      guard let work = page.resultAddress(hit.url) else { continue }
      page.rememberResult(hit.url)
      guard known.insert(work.lastPathComponent).inserted else { continue }
      let entry = engine.candidate(
        hit.title, site: site, origin: .post, url: work,
        product: product, term: term, excerpt: hit.excerpt ?? "", useAI: useAI)
      entries.append(entry)
      added += 1
    }
    return added
  }

  func analyzePending(summary: String = "") {
    guard !working, !editingProduct, !busy, commentJob == nil, useAI else { return }
    let pending = entries.filter(\.needsAnalysis)
    guard !pending.isEmpty else { return }
    let request = CodexQuery(
      program: executable, apiKey: apiMode ? apiKey.trim : nil,
      site: site, topic: product)
    do { try request.validate() } catch {
      info = "结果已保留。" + error.localizedDescription
      searchStatus = info
      return
    }
    let ticket = UUID()
    analysisTicket = ticket
    analyzing = true
    analysisWork = Task { [weak self] in
      guard let self, ticket == analysisTicket else { return }
      var issue: String?
      do {
        let more = try await classify(pending, request: request, ticket: ticket)
        if !more.isEmpty {
          _ = try await classify(more, request: request, ticket: ticket)
        }
      } catch {
        issue = error.localizedDescription
      }
      guard ticket == analysisTicket else { return }
      analysisWork = nil
      analyzing = false
      entries.sort { $0.rank > $1.rank }
      stage = count(.reply) > 0 ? .reply : (count(.watch) > 0 ? .watch : .skip)
      let prefix = summary.isEmpty ? "" : summary + " · "
      searchStatus = prefix + "已分析 \(pending.count - pendingCount) 条，当前产品待答疑 \(count(.reply)) 条。"
      if pendingCount > 0 {
        searchStatus += "未完成 \(pendingCount) 条。" + (issue ?? CLIProblem.analysis.rawValue)
      }
      info = searchStatus
    }
  }

  private func classify(_ pending: [Entry], request: CodexQuery, ticket: UUID) async throws
    -> [Entry]
  {
    var withBody: [Entry] = []
    let phase = pending.allSatisfy(\.hasBody) ? "复核正文" : "分析"
    for offset in stride(from: 0, to: pending.count, by: CodexQuery.batchSize) {
      let rows = Array(pending.dropFirst(offset).prefix(CodexQuery.batchSize))
      searchStatus =
        "Codex 正在\(phase)第 \(offset + 1)–\(offset + rows.count) 条，共 \(pending.count) 条。"
      info = searchStatus
      batchStarted = Date()
      let task = Task.detached(priority: .userInitiated) { try request.analyze(rows) }
      activeAnalysis = task
      let result = await task.result
      guard ticket == analysisTicket, product == request.topic else { throw CancellationError() }
      activeAnalysis = nil
      batchStarted = nil
      let decisions = try result.get()
      for (i, row) in rows.enumerated() {
        guard let decision = decisions[i],
          let index = entries.firstIndex(where: { $0.id == row.id }),
          entries[index].needsAnalysis
        else { continue }
        if decision.kind == .demand, row.site == .red, !row.searchTerm.isEmpty,
          !row.hasBody, let source = pages[.red], source.account == .connected
        {
          searchStatus = "正在核对小红书原文 · 第 \(offset+i+1)/\(pending.count) 条"
          info = searchStatus
          let content = await NoteContent.read(row, source: source)
          guard ticket == analysisTicket, entries.indices.contains(index),
            entries[index].id == row.id
          else { throw CancellationError() }
          switch content {
          case .text(let body):
            entries[index].hasBody = true
            if engine.sensitive(body) || engine.declined(body) {
              entries[index].kind = .excluded
              entries[index].stage = .skip
              entries[index].reason = "正文有敏感信息、拒绝回复或需求已解决的信号，未发送正文。"
            } else {
              entries[index].excerpt = body
              entries[index].reason = "已读取笔记正文，等待 AI 复核。"
              withBody.append(entries[index])
            }
            continue
          case .verification:
            throw StationProblem("平台要求登录或验证，请在账号设置中完成后继续分析。")
          case .unavailable:
            entries[index].kind = .unclear
            entries[index].reason = "未能核对原帖，请打开笔记确认。"
            continue
          case .noText: break
          }
        }
        decision.apply(to: &entries[index], engine: engine)
      }
    }
    return withBody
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
    analysisTicket = UUID()
    analysisWork?.cancel()
    analysisWork = nil
    activeAnalysis?.cancel()
    activeAnalysis = nil
    batchStarted = nil
    if analyzing {
      analyzing = false
      searchStatus = "分析已停止。其余 \(pendingCount) 条保留在全部结果中，可继续分析。"
      info = searchStatus
    }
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
    saved.removeAll()
    product = ""
    focusedReply = nil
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
    searchWord = ""
    topic = ""
    info = "队列与搜索词已清空。登录数据单独管理。"
  }

  func count(_ s: Stage) -> Int { entries.filter { $0.stage == s }.count }
  func moveToReply(_ id: UUID) {
    guard !working, !editingProduct, commentJob == nil,
      let i = entries.firstIndex(where: { $0.id == id }),
      entries[i].kind != .protected, commentResults[id]?.locked != true
    else { return }
    entries[i].stage = .reply
    focusedReply = id
    stage = .reply
    destination = .review
  }
  func loadSamples() {
    selectProduct("镜架定制 · 本地示例")
    link = ""
    origin = .comment
    raw = samples
    run(sample: true)
  }
  func run(sample: Bool = false) {
    guard !working && !busy && commentJob == nil else { return }
    if product.isEmpty && !topic.trim.isEmpty { selectProduct(topic) }
    guard !product.isEmpty && !editingProduct else {
      info = "请先输入并选定产品，再整理问题。"
      return
    }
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
      guard (2...300).contains(line.count), !engine.sensitive(line) else {
        skipped += 1
        continue
      }
      let e = engine.candidate(
        line, site: site, origin: origin, url: url,
        product: product, useAI: useAI && !sample)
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
    if useAI && !sample && added > 0 {
      destination = .results
      analyzePending(summary: info)
    }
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
        Text(entry.label).font(.system(size: 12, weight: .bold)).foregroundStyle(
          accent
        ).padding(.horizontal, 8).padding(.vertical, 4).background(accent.opacity(0.09))
          .cornerRadius(5)
        Text(entry.site.rawValue + " · " + entry.origin.rawValue).foregroundStyle(.secondary)
        Spacer()
        Text(entry.reason).font(.callout).foregroundStyle(.secondary).lineLimit(2).help(
          entry.reason)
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
        } else if !locked && entry.kind != .protected
          && (entry.stage == .watch || !entry.draft.isEmpty)
        {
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
