import SwiftUI
import UniformTypeIdentifiers
import WebKit

private struct CodexSettings: View {
  @ObservedObject var s: Store
  @Environment(\.dismiss) var dismiss
  @State private var useKey = false
  @State private var key = ""
  @State private var path = ""
  private var validKey: Bool {
    !useKey || (key.trim.hasPrefix("sk-") && key.trim.count >= 16 && !key.trim.has(#"\s"#))
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Label("Codex 搜索设置", systemImage: "sparkle.magnifyingglass").font(.title2.bold())
      Text("授权方式").font(.headline)
      Picker("授权方式", selection: $useKey) {
        Text("使用已有 CLI 登录").tag(false)
        Text("OpenAI API Key").tag(true)
      }.pickerStyle(.segmented).labelsHidden()
      if useKey {
        SecureField("输入 OpenAI API Key（sk-…）", text: $key).textFieldStyle(.roundedBorder)
        Text("仅本次运行有效。密钥只交给下方选择的本机 CLI，使用独立的临时配置，不改动已有登录。API 用量单独计费。")
          .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      } else {
        Text("复用这台 Mac 上 Codex 的现有登录。如果没有登录，可切换到 API Key，无需在浏览器中授权。")
          .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      Divider()
      Text("本机 Codex CLI").font(.headline)
      Text(path.isEmpty ? "未找到 CLI，请选择已安装的 codex。" : path)
        .font(.system(.callout, design: .monospaced)).textSelection(.enabled).fixedSize(
          horizontal: false, vertical: true)
      HStack {
        Menu("检测到的程序") {
          ForEach(CodexQuery.candidates, id: \.self) { p in Button(p) { path = p } }
        }.fixedSize()
        Button("选择程序…") {
          let panel = NSOpenPanel()
          panel.canChooseDirectories = false
          panel.canChooseFiles = true
          panel.treatsFilePackagesAsDirectories = true
          panel.showsHiddenFiles = true
          if panel.runModal() == .OK, let file = panel.url { path = file.path }
        }
      }
      Text(
        "仅选择可信的官方 codex 可执行文件。搜索会发送产品和平台。启用 AI 分析会另行发送公开标题、摘要、意向笔记正文摘录和已确认导入的发言，不发送作品链接、登录信息或历史草稿。"
      )
      .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      if !path.isEmpty
        && (!FileManager.default.isExecutableFile(atPath: path)
          || URL(fileURLWithPath: path).lastPathComponent != "codex")
      {
        Text("请选择名为 codex 的可执行文件。").foregroundStyle(.orange)
      }
      HStack {
        if !s.apiKey.isEmpty {
          Button("清除此会话的密钥", role: .destructive) {
            key = ""
            s.apiKey = ""
            s.apiMode = false
            useKey = false
          }
        }
        Spacer()
        Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("应用设置") {
          s.executable = path
          UserDefaults.standard.set(path, forKey: "chosenCodex")
          s.apiMode = useKey
          s.apiKey = useKey ? key.trim : ""
          s.searchStatus = "已设置。下次搜索时验证授权。"
          dismiss()
        }.buttonStyle(.borderedProminent).tint(accent)
          .disabled(
            !validKey || !FileManager.default.isExecutableFile(atPath: path)
              || URL(fileURLWithPath: path).lastPathComponent != "codex")
      }
    }.padding(24).frame(width: 520)
      .onAppear {
        useKey = s.apiMode
        key = s.apiKey
        path = s.executable
      }
      .onDisappear { key = "" }
  }
}

private struct SelectArea: View {
  let submit: (CGRect) -> Void
  let cancel: () -> Void
  @State private var rect = CGRect.zero
  var body: some View {
    ZStack {
      Color.black.opacity(0.18)
      Rectangle().stroke(Color.white, lineWidth: 2).background(accent.opacity(0.12))
        .frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY)
      if rect.isEmpty {
        VStack(spacing: 10) {
          Text("拖动框选问题文字，松开后送入本机识别").font(.headline)
          Text("避开二维码、私信、昵称和个人资料。").font(.callout)
          Button("取消框选", action: cancel)
        }.padding(20).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
      }
    }.contentShape(Rectangle()).gesture(
      DragGesture(minimumDistance: 3)
        .onChanged { v in
          rect =
            CGRect(
              x: v.startLocation.x, y: v.startLocation.y, width: v.translation.width,
              height: v.translation.height
            ).standardized
        }
        .onEnded { _ in submit(rect) }
    )
    .onExitCommand(perform: cancel)
  }
}

private struct RedWorkspace: View {
  @ObservedObject var s: Store
  @ObservedObject var page: PlatformPage
  var body: some View {
    if page.account == .verify {
      VStack(spacing: 12) {
        HStack {
          Text("请在小红书官方页面完成验证，完成后会自动继续。")
          Spacer()
          Button("取消") { s.cancelSearch() }
        }.padding(.horizontal, 16).padding(.top, 12)
        WebPanel(web: page.web).id(ObjectIdentifier(page.web))
      }
    } else {
      RedDashboard(store: s, page: page)
    }
  }
}

private struct SiteContent: View {
  @ObservedObject var s: Store
  @ObservedObject var page: PlatformPage
  @State private var confirmClear = false
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 9) {
        if page.site == .red {
          Button("返回工作台") { s.returnToDashboard() }
        }
        Button {
          s.cancelSearch()
          page.web.goBack()
        } label: {
          Image(systemName: "chevron.left")
        }.help("后退")
        Button {
          s.cancelSearch()
          page.web.goForward()
        } label: {
          Image(systemName: "chevron.right")
        }.help("前进")
        Button {
          s.cancelSearch()
          page.retryPage()
        } label: {
          Image(systemName: "arrow.clockwise")
        }.help("重新加载")
        Text(page.host.isEmpty ? page.site.rawValue : page.host).font(.callout).foregroundStyle(
          .secondary
        ).lineLimit(1)
        if page.loading || page.clearing { ProgressView().controlSize(.small) }
        Spacer()
        Button(page.site == .red ? "平台首页" : "平台首页 · 登录") {
          s.cancelSearch()
          s.capturing = false
          page.open(page.site.startPage)
        }
        Button(s.capturing ? "取消框选" : "框选识别") { s.capturing.toggle() }
          .disabled(s.searching || !page.didOpen || s.busy || page.loading && page.host.isEmpty)
        Menu {
          Button("关联当前作品") { s.saveCurrentLink() }
          Button("放大网页") { page.web.pageZoom = min(1.5, page.web.pageZoom + 0.1) }
          Button("缩小网页") { page.web.pageZoom = max(0.6, page.web.pageZoom - 0.1) }
          Button("恢复缩放") { page.web.pageZoom = 1 }
          Divider()
          Button("清除此平台登录数据…", role: .destructive) { confirmClear = true }
        } label: {
          Image(systemName: "ellipsis.circle")
        }.menuStyle(.borderlessButton).fixedSize()
      }.padding(.horizontal, 14).frame(height: 46).background(.white)
        .disabled(page.clearing)
      Divider()
      if s.searching || !s.retryTerms.isEmpty {
        HStack(spacing: 10) {
          if s.searching { ProgressView().controlSize(.small) }
          Text(s.searchStatus).lineLimit(3).fixedSize(horizontal: false, vertical: true)
          Spacer()
          if s.searching {
            Button("停止") { s.cancelSearch() }
          } else {
            Button("继续未完成的搜索") { s.runTerms(s.retryTerms) }
            Button("关闭") { s.cancelSearch() }
          }
        }.padding(12).background(accent.opacity(0.08))
      }
      if let notice = page.notice, s.retryTerms.isEmpty {
        HStack {
          Text(notice).fixedSize(horizontal: false, vertical: true)
          Spacer()
          Button("关闭") { page.notice = nil }
        }
        .font(.callout).padding(10).background(.orange.opacity(0.12))
      }
      if page.didOpen {
        WebPanel(web: page.web).id(ObjectIdentifier(page.web))
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .overlay {
            if s.capturing { SelectArea(submit: s.capture, cancel: { s.capturing = false }) }
          }
      } else {
        VStack(spacing: 17) {
          Image(systemName: "rectangle.connected.to.line.below").font(.system(size: 36))
            .foregroundStyle(accent)
          Text("在 Hunter 内浏览" + page.site.rawValue).font(.title2.bold())
          Text("输入产品需求，点「Codex 搜索」自动逐词查找并筛选作品。\n如需扫码或短信验证，在这里完成后会继续搜索。")
            .multilineTextAlignment(.center).foregroundStyle(.secondary).lineSpacing(4)
          Button("打开" + page.site.rawValue + "首页") { page.open(page.site.startPage) }
            .buttonStyle(.borderedProminent).tint(accent).controlSize(.large).disabled(
              page.clearing)
          Text("两个平台分别保留会话。可从右上角菜单清除登录数据。").font(.callout).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }.alert("清除" + page.site.rawValue + "的登录与网页数据？", isPresented: $confirmClear) {
      Button("取消", role: .cancel) {}
      Button("清除", role: .destructive) {
        s.cancelSearch()
        s.capturing = false
        Task { await page.clearLogin() }
      }
    } message: {
      Text("仅清除本应用中该平台的 Cookie 和缓存。另一个平台及 Codex 授权不受影响。")
    }
  }
}

private struct SearchPane: View {
  @ObservedObject var s: Store
  @ObservedObject var page: PlatformPage
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("产品 / 搜索主题").font(.headline)
        Spacer()
        Button(s.apiMode ? "API Key 设置" : "Codex 设置") { s.configuring = true }
          .disabled(s.working)
      }
      TextField("输入产品或服务，如定制眼镜", text: $s.topic, axis: .vertical)
        .lineLimit(2...4).textFieldStyle(.roundedBorder).disabled(s.working || s.busy)
        .accessibilityIdentifier("productInput")
      HStack {
        Menu("切换产品") {
          ForEach(s.products, id: \.self) { name in
            Button(name) { s.selectProduct(name) }
          }
        }.fixedSize().disabled(s.products.isEmpty)
        Spacer()
        if s.editingProduct && !s.topic.trim.isEmpty {
          Button("进入此产品") { s.selectProduct(s.topic) }
        } else {
          Text(s.product.isEmpty ? "还未选择产品" : "当前 · " + s.product)
            .lineLimit(1).foregroundStyle(.secondary).help(s.product)
        }
      }.disabled(s.working || s.busy)
      Toggle("AI 分析需求并拟稿", isOn: $s.useAI).toggleStyle(.switch)
        .disabled(s.working || s.busy)
      Text(
        s.useAI
          ? "通过 Codex 分析公开标题、摘要、意向笔记正文摘录和导入的发言。请先移除个人信息。" : "只在本机整理结果。镜架主题有本地规则，其他产品可稍后启用 AI 分析。"
      )
      .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      HStack {
        if s.working {
          if page.account.needsUser {
            Image(systemName: "iphone").foregroundStyle(accent)
          } else {
            ProgressView().controlSize(.small)
          }
          Button(s.accountOnly ? "取消账号配置" : (s.analyzing ? "停止分析" : "取消搜索")) { s.cancelSearch() }
        } else {
          Button {
            s.capturing = false
            s.destination = .web
            s.research()
          } label: {
            Text("Codex 搜索 · " + s.site.rawValue).frame(maxWidth: .infinity)
          }
          .buttonStyle(.borderedProminent).tint(accent).controlSize(.large).disabled(
            s.topic.trim.isEmpty || s.busy)
        }
      }
      Text(
        s.searchStatus.isEmpty
          ? (s.apiMode ? "API 用量单独计费。" : "复用本机 Codex CLI 登录。") : s.searchStatus
      )
      .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      if let start = s.batchStarted {
        Text("本批已等待 \(start, style: .timer)，最多 \(Int(CodexQuery.analysisTimeout)) 秒。停止后可继续分析。")
          .font(.callout).monospacedDigit().foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      if !s.editingProduct, let plan = s.plans[s.site] {
        ForEach(plan.terms, id: \.self) { term in
          Button {
            s.runTerms([term])
          } label: {
            HStack {
              Image(systemName: "magnifyingglass")
              Text(term).lineLimit(2)
              Spacer()
              Image(systemName: "arrow.up.right")
            }
            .contentShape(Rectangle())
          }.buttonStyle(.plain).foregroundStyle(accent).disabled(s.working)
        }
        if !s.working && plan.terms.count > 1 {
          Button("重新搜索全部 \(plan.terms.count) 组词") { s.runTerms(plan.terms) }
        }
        if !plan.pages.isEmpty {
          DisclosureGroup("候选公开作品 · 需核实") {
            ForEach(plan.pages, id: \.url) { item in
              Button {
                s.browse(item.url, on: s.site)
              } label: {
                Text(item.title).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
              }
              .buttonStyle(.plain).foregroundStyle(accent).padding(.top, 6)
            }
          }
        }
      }
      Divider()
      HStack {
        Text("直接站内搜索").font(.headline)
        Spacer()
        Menu("历史与示例") {
          ForEach(s.products, id: \.self) { w in Button(w) { s.searchWord = w } }
          Menu("镜架示例") {
            ForEach(terms, id: \.self) { w in Button(w) { s.searchWord = w } }
          }
        }.fixedSize().disabled(s.working)
      }
      HStack {
        TextField("输入搜索词", text: $s.searchWord).textFieldStyle(.roundedBorder)
          .accessibilityIdentifier("directTerm")
          .onSubmit {
            s.openSearch(s.searchWord)
          }
        Button("搜索") {
          s.openSearch(s.searchWord)
        }.disabled(s.searchWord.trim.isEmpty)
      }.disabled(s.working || s.busy)
      Text("使用输入的搜索词作为独立产品，不扩展关键词。")
        .font(.callout).foregroundStyle(.secondary)
    }
  }
}

private struct ImportPane: View {
  @ObservedObject var s: Store
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("整理问题").font(.headline)
        Spacer()
        Picker("来源", selection: $s.origin) {
          ForEach(Origin.allCases) { m in Text(m.rawValue).tag(m) }
        }.labelsHidden().fixedSize()
      }
      HStack {
        TextField("作品链接（可选）", text: $s.link).textFieldStyle(.roundedBorder)
        Button("用当前页") { s.saveCurrentLink() }.disabled(s.destination != .web)
      }
      HStack {
        Button("粘贴截图或文字") { s.paste() }
        Button("选择截图") { s.choose() }
        if s.busy { ProgressView().controlSize(.small) }
      }.disabled(s.busy)
      TextEditor(text: $s.raw).font(.system(size: 14)).lineSpacing(4).padding(6).frame(height: 108)
        .background(.white).overlay(RoundedRectangle(cornerRadius: 6).stroke(.gray.opacity(0.35)))
      Text("同一作品每行一条发言。先校对识别结果，移除昵称、联系方式及健康资料。").font(.callout).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      Button {
        s.run()
      } label: {
        Text("筛选需求并起草回复").frame(maxWidth: .infinity)
      }
      .controlSize(.large).buttonStyle(.borderedProminent).tint(accent).disabled(
        s.busy || s.raw.trim.isEmpty)
    }
  }
}

private struct ResultsPane: View {
  @ObservedObject var s: Store
  @State private var filter: LeadKind?
  @State private var query = ""

  var body: some View {
    let visible = s.entries.filter { item in
      (filter == nil || item.kind == filter)
        && (query.trim.isEmpty
          || [item.line, item.excerpt, item.searchTerm, item.reason].contains {
            $0.localizedCaseInsensitiveContains(query.trim)
          })
    }
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        VStack(alignment: .leading, spacing: 4) {
          Text(s.product.isEmpty ? "全部搜索结果" : s.product)
            .font(.title2.bold()).foregroundStyle(ink).lineLimit(2).textSelection(.enabled)
          Text(
            "共 \(s.entries.count) 条  ·  待答疑 \(s.count(.reply))  ·  待核对 \(s.count(.watch))  ·  已过滤 \(s.count(.skip))  ·  已处理 \(s.count(.done))"
          )
          .font(.callout).foregroundStyle(.secondary)
        }
        Spacer()
        if s.analyzing {
          ProgressView().controlSize(.small)
          Button("停止分析") { s.cancelSearch() }
        } else if s.pendingCount > 0 {
          Button("分析剩余 \(s.pendingCount) 条") { s.analyzePending() }
            .disabled(!s.useAI || s.editingProduct || s.busy || s.searching)
        }
        Button("查看待答疑") {
          s.stage = .reply
          s.destination = .review
        }.buttonStyle(.borderedProminent).tint(accent).disabled(s.count(.reply) == 0)
      }
      HStack {
        TextField("搜索标题、摘要或理由", text: $query).textFieldStyle(.roundedBorder)
        Picker("类型", selection: $filter) {
          Text("所有类型").tag(LeadKind?.none)
          ForEach(LeadKind.allCases, id: \.self) { kind in
            Text("\(kind.rawValue) · \(s.entries.filter{$0.kind == kind}.count)").tag(
              Optional(kind))
          }
        }.labelsHidden().frame(width: 155)
        Text("\(visible.count) 条").font(.callout).foregroundStyle(.secondary)
      }
      if visible.isEmpty {
        Spacer()
        Text(s.entries.isEmpty ? "搜索或导入后，可在这里查看每条结果及判断理由。" : "没有匹配的条目，请调整筛选条件。")
          .frame(maxWidth: .infinity).foregroundStyle(.secondary)
        Spacer()
      } else {
        ScrollView {
          LazyVStack(spacing: 10) {
            ForEach(visible) { item in
              VStack(alignment: .leading, spacing: 8) {
                HStack {
                  Text(item.label).bold().foregroundStyle(item.stage == .reply ? accent : ink)
                  Text(item.stage.rawValue).foregroundStyle(.secondary)
                  Spacer()
                  Text(
                    item.site.rawValue + " · "
                      + (item.searchTerm.isEmpty ? "手动导入" : item.searchTerm)
                  )
                  .lineLimit(1).foregroundStyle(.secondary)
                }.font(.callout)
                Text(item.line).font(.system(size: 15, weight: .medium)).textSelection(.enabled)
                if !item.excerpt.isEmpty {
                  Text(item.excerpt).lineLimit(3).textSelection(.enabled)
                }
                Text(item.reason).foregroundStyle(.secondary).textSelection(.enabled)
                if !item.draft.isEmpty {
                  Text(item.draft).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(cream, in: RoundedRectangle(cornerRadius: 6)).textSelection(
                      .enabled)
                }
                HStack {
                  Text(
                    item.searchTerm.isEmpty
                      ? item.origin.rawValue
                      : (item.excerpt.isEmpty ? "依据作品标题" : (item.hasBody ? "依据标题与正文" : "依据标题与摘要"))
                  )
                  .foregroundStyle(.secondary).font(.caption)
                  Spacer()
                  if let link = item.url {
                    Button("打开原帖") { s.browse(link, on: item.site) }
                  }
                  if item.stage == .watch || item.stage == .skip, item.kind != .protected,
                    s.commentResults[item.id]?.locked != true
                  {
                    Button("转入待答疑") { s.moveToReply(item.id) }
                  } else if item.stage == .reply, s.commentResults[item.id]?.locked != true {
                    Button("编辑答复") { s.moveToReply(item.id) }
                  }
                }.disabled(s.working || s.editingProduct)
              }.padding(15).frame(maxWidth: .infinity, alignment: .leading)
                .background(.white, in: RoundedRectangle(cornerRadius: 10))
            }
          }.padding(1)
        }.id(filter)
      }
    }.padding(18).frame(maxWidth: .infinity)
  }
}

private struct Queue: View {
  @ObservedObject var s: Store
  private var batchControls: some View {
    let plan = s.pendingComments
    let count = plan.items.count
    let excluded = s.count(.reply) - count
    return HStack(spacing: 16) {
      VStack(alignment: .leading, spacing: 3) {
        Text(count == 0 ? "暂无可批量发布的小红书草稿" : plan.description)
          .font(.headline)
        if count > 0 {
          Text("点击即按顺序公开发布当前草稿。").foregroundStyle(.secondary)
        }
        if excluded > 0 {
          Text("另有 \(excluded) 条不符合条件，保留在队列中。")
            .foregroundStyle(.secondary)
            .help("仅处理有原帖链接和草稿的小红书条目，重复或已提交的目标不再发送。")
        }
        if plan.hasRepeatedDrafts {
          Text("有内容相同的草稿，建议先按问题分别修改。").foregroundStyle(.orange)
        }
      }.font(.callout)
      Spacer()
      Button {
        s.publishAll()
      } label: {
        Label("一键全部评论（\(count)）", systemImage: "paperplane.fill")
      }
      .accessibilityIdentifier("publishAllComments")
      .buttonStyle(.borderedProminent).controlSize(.large).tint(accent)
      .disabled(count == 0 || s.busy || s.searching)
    }.padding(12).background(.white, in: RoundedRectangle(cornerRadius: 10))
  }

  var body: some View {
    VStack(spacing: 16) {
      if !s.product.isEmpty {
        HStack {
          Text(s.product).font(.headline).lineLimit(1)
          Spacer()
          if s.editingProduct { Text("产品已修改，请先进入新产品或切回原产品。").foregroundStyle(.orange) }
        }
      }
      Picker("", selection: $s.stage) {
        ForEach(Stage.allCases) { st in Text(st.rawValue + "  " + String(s.count(st))).tag(st) }
      }.labelsHidden().pickerStyle(.segmented).disabled(s.commentJob != nil)
      if let job = s.commentJob {
        HStack {
          ProgressView().controlSize(.small)
          VStack(alignment: .leading, spacing: 4) {
            if let batch = s.commentBatch {
              Text("第 \(batch.index + 1)/\(batch.items.count) 条 · \(job.entry.line)")
                .font(.headline).lineLimit(1)
            }
            Text(s.info).font(.callout)
          }
          Spacer()
          if let batch = s.commentBatch {
            Button(batch.stopAfterCurrent ? "正在停止…" : (job.dispatched ? "停止后续评论" : "停止全部")) {
              s.stopBatch()
            }.disabled(batch.stopAfterCurrent)
          } else if !job.dispatched {
            Button("取消发送") { s.stopComment() }
          }
        }.padding(12).background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
          .background {
            WebPanel(web: job.page.web).id(ObjectIdentifier(job))
              .frame(width: 1140, height: 720).frame(width: 1, height: 1)
              .clipped().allowsHitTesting(false).accessibilityHidden(true)
          }
      } else if !s.editingProduct && !s.working && s.stage == .reply && s.count(.reply) > 0 {
        batchControls
      }
      if s.count(s.stage) == 0 {
        Spacer()
        Image(systemName: "bubble.left.and.text.bubble.right").font(.system(size: 30))
          .foregroundStyle(accent)
        Text(s.entries.isEmpty ? "发起搜索后，符合条件的标题会自动进入队列。也可框选或导入发言。" : "这组暂时没有内容。").foregroundStyle(
          .secondary)
        if s.entries.isEmpty {
          Button("载入示例") { s.loadSamples() }.disabled(
            s.working || s.busy || !s.raw.trim.isEmpty || !s.link.trim.isEmpty)
        }
        Spacer()
      } else {
        ScrollViewReader { proxy in
          ScrollView {
            LazyVStack(spacing: 12) {
              ForEach($s.entries) { $entry in
                if entry.stage == s.stage { Piece(entry: $entry, store: s).id(entry.id) }
              }
            }.padding(1)
          }.id(s.stage).disabled(s.commentJob != nil || s.working || s.editingProduct)
            .onAppear {
              if let id = s.focusedReply {
                proxy.scrollTo(id, anchor: .top)
                s.focusedReply = nil
              }
            }
        }
      }
    }.padding(18).frame(maxWidth: .infinity)
  }
}

struct Desk: View {
  @ObservedObject var s: Store
  @State private var clear = false
  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 14) {
        Image(systemName: "eyeglasses").font(.system(size: 26, weight: .medium)).foregroundStyle(
          accent)
        HStack(alignment: .firstTextBaseline, spacing: 5) {
          Text("Hunter").font(.title2.bold())
          Text(
            Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
          )
          .font(.caption).foregroundStyle(.secondary)
        }
        Divider().frame(height: 20)
        Picker("平台", selection: Binding(get: { s.site }, set: { s.switchPlatform($0) })) {
          ForEach(Site.allCases) { site in Text(site.rawValue).tag(site) }
        }.pickerStyle(.segmented).labelsHidden().fixedSize().disabled(s.busy)
        Spacer()
        Picker("工作区", selection: $s.destination) {
          Text(s.site == .red ? "搜索工作台" : "站内浏览").tag(Store.Destination.web)
          Text("全部搜索结果").tag(Store.Destination.results)
          Text("答疑队列  \(s.count(.reply))").tag(Store.Destination.review)
        }.pickerStyle(.segmented).labelsHidden().frame(width: 330)
        Spacer()
        Button("载入示例") { s.loadSamples() }.disabled(
          s.working || s.busy || !s.raw.trim.isEmpty || !s.link.trim.isEmpty)
        Button("清空工作区") { clear = true }.disabled(s.busy)
      }.padding(.horizontal, 20).frame(height: 57).background(.white)
        .disabled(s.commentJob != nil)
      Divider()
      HStack(spacing: 0) {
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            if s.site == .red { RedSettingsRow(store: s, page: s.page) }
            SearchPane(s: s, page: s.page)
            Divider()
            ImportPane(s: s).disabled(s.working || (!s.product.isEmpty && s.editingProduct))
          }.padding(18)
        }.frame(width: 334).background(.white).disabled(s.commentJob != nil)
        Divider()
        if s.destination == .web {
          if s.site == .red && !s.showingSite {
            RedWorkspace(s: s, page: s.page)
          } else {
            SiteContent(s: s, page: s.page).id(s.site)
          }
        } else if s.destination == .results {
          ResultsPane(s: s).id(s.product)
        } else {
          Queue(s: s).id(s.product)
        }
      }
      Divider()
      HStack {
        Text(s.info).lineLimit(2)
        Spacer()
        Text("搜索不会自动发布").foregroundStyle(.secondary)
      }.font(.callout).padding(.horizontal, 18).frame(height: 36).background(.white)
    }.background(cream).frame(minWidth: 1020, minHeight: 690).preferredColorScheme(.light)
      .onChange(of: s.destination) { _, new in
        s.capturing = false
        if new != .web {
          if s.searching { s.cancelSearch() }
          s.page.web.pauseAllMediaPlayback(completionHandler: nil)
        }
      }
      .sheet(isPresented: $s.configuring) { CodexSettings(s: s) }
      .alert("清空工作区？", isPresented: $clear) {
        Button("取消", role: .cancel) {}
        Button("清空", role: .destructive) { s.clearWorkspace() }
      } message: {
        Text("将清除所有产品的搜索结果、识别内容和草稿。平台会话与授权设置单独管理。")
      }
  }
}
