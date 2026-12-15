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
      Text("仅选择可信的官方 codex 可执行文件。点击「Codex 搜索」才会调用 CLI。发送内容为搜索主题和平台名称，不含识别区、网页会话或回复队列。")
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

private struct SiteContent: View {
  @ObservedObject var s: Store
  @ObservedObject var page: PlatformPage
  @State private var confirmClear = false
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 9) {
        Button {
          page.web.goBack()
        } label: {
          Image(systemName: "chevron.left")
        }.help("后退")
        Button {
          page.web.goForward()
        } label: {
          Image(systemName: "chevron.right")
        }.help("前进")
        Button {
          page.retryPage()
        } label: {
          Image(systemName: "arrow.clockwise")
        }.help("重新加载")
        Text(page.host.isEmpty ? page.site.rawValue : page.host).font(.callout).foregroundStyle(
          .secondary
        ).lineLimit(1)
        if page.loading || page.clearing { ProgressView().controlSize(.small) }
        Spacer()
        Button("平台首页 · 登录") {
          s.cancelSearch()
          s.capturing = false
          page.open(page.site.startPage)
        }
        Button(s.capturing ? "取消框选" : "框选识别") { s.capturing.toggle() }
          .disabled(!page.didOpen || s.busy || page.loading && page.host.isEmpty)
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
      if let notice = page.notice {
        HStack {
          Text(notice).fixedSize(horizontal: false, vertical: true)
          Spacer()
          if let keyword = page.pendingTerm {
            Button("重试搜索") { page.retrySearch() }
            Button("复制词并进入首页") {
              copyText(keyword)
              page.open(page.site.startPage)
              s.info = "关键词已复制。可在平台首页的搜索框按 ⌘V，再按回车。"
            }
          }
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
          Text("从左侧发起搜索，或打开平台首页后点「登录」。\n扫码和短信验证在平台自己的页面完成，以页面提供的方式为准。")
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
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Label("搜索主题", systemImage: "sparkle.magnifyingglass").font(.headline)
        Spacer()
        Button(s.apiMode ? "API Key 设置" : "Codex 设置") { s.configuring = true }
          .disabled(s.searching)
      }
      TextField("输入产品和用户困扰", text: $s.topic, axis: .vertical)
        .lineLimit(2...4).textFieldStyle(.roundedBorder).disabled(s.searching)
      HStack {
        if s.searching {
          ProgressView().controlSize(.small)
          Button("取消搜索") { s.cancelSearch() }
        } else {
          Button {
            s.capturing = false
            s.destination = .web
            s.research()
          } label: {
            Text("Codex 搜索 · " + s.site.rawValue).frame(maxWidth: .infinity)
          }
          .buttonStyle(.borderedProminent).tint(accent).controlSize(.large).disabled(
            s.topic.trim.isEmpty)
        }
      }
      Text(
        s.searchStatus.isEmpty
          ? (s.apiMode ? "仅发送主题与平台名，API 单独计费。" : "复用 CLI 登录，仅发送主题与平台名。") : s.searchStatus
      )
      .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      if let plan = s.plans[s.site] {
        ForEach(plan.terms, id: \.self) { term in
          Button {
            s.cancelSearch()
            s.openSearch(term)
          } label: {
            HStack {
              Image(systemName: "magnifyingglass")
              Text(term).lineLimit(2)
              Spacer()
              Image(systemName: "arrow.up.right")
            }
            .contentShape(Rectangle())
          }.buttonStyle(.plain).foregroundStyle(accent)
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
        Menu("词库") { ForEach(terms, id: \.self) { w in Button(w) { s.searchWord = w } } }
          .fixedSize()
      }
      HStack {
        TextField("输入搜索词", text: $s.searchWord).textFieldStyle(.roundedBorder)
          .onSubmit {
            s.cancelSearch()
            s.openSearch(s.searchWord)
          }
        Button("搜索") {
          s.cancelSearch()
          s.openSearch(s.searchWord)
        }.disabled(s.searchWord.trim.isEmpty)
        Button {
          copyText(s.searchWord)
          s.info = "已复制关键词，可粘贴至当前页面的搜索框。"
        } label: {
          Image(systemName: "doc.on.doc")
        }.disabled(s.searchWord.trim.isEmpty).help("复制搜索词")
      }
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

private struct Queue: View {
  @ObservedObject var s: Store
  var body: some View {
    VStack(spacing: 16) {
      Picker("", selection: $s.stage) {
        ForEach(Stage.allCases) { st in Text(st.rawValue + "  " + String(s.count(st))).tag(st) }
      }.labelsHidden().pickerStyle(.segmented)
      if s.count(s.stage) == 0 {
        Spacer()
        Image(systemName: "bubble.left.and.text.bubble.right").font(.system(size: 30))
          .foregroundStyle(accent)
        Text(s.entries.isEmpty ? "从站内浏览页框选问题，或在左侧粘贴发言。" : "这组暂时没有内容。").foregroundStyle(.secondary)
        if s.entries.isEmpty {
          Button("载入示例") { s.loadSamples() }.disabled(
            s.busy || !s.raw.trim.isEmpty || !s.link.trim.isEmpty)
        }
        Spacer()
      } else {
        ScrollView {
          LazyVStack(spacing: 12) {
            ForEach($s.entries) { $entry in
              if entry.stage == s.stage { Piece(entry: $entry, store: s) }
            }
          }.padding(1)
        }.id(s.stage)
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
        Text("Hunter").font(.title2.bold())
        Divider().frame(height: 20)
        Picker("平台", selection: Binding(get: { s.site }, set: { s.switchPlatform($0) })) {
          ForEach(Site.allCases) { site in Text(site.rawValue).tag(site) }
        }.pickerStyle(.segmented).labelsHidden().fixedSize().disabled(s.busy)
        Spacer()
        Picker("工作区", selection: $s.destination) {
          Text("站内浏览").tag(Store.Destination.web)
          Text("答疑队列  \(s.count(.reply))").tag(Store.Destination.review)
        }.pickerStyle(.segmented).labelsHidden().frame(width: 230)
        Spacer()
        Button("载入示例") { s.loadSamples() }.disabled(
          s.busy || !s.raw.trim.isEmpty || !s.link.trim.isEmpty)
        Button("清空工作区") { clear = true }.disabled(s.busy)
      }.padding(.horizontal, 20).frame(height: 57).background(.white)
      Divider()
      HStack(spacing: 0) {
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            SearchPane(s: s)
            Divider()
            ImportPane(s: s)
          }.padding(18)
        }.frame(width: 334).background(.white)
        Divider()
        if s.destination == .web { SiteContent(s: s, page: s.page).id(s.site) } else { Queue(s: s) }
      }
      Divider()
      HStack {
        Text(s.info).lineLimit(2)
        Spacer()
        Text("本地识别 · 手动发布").foregroundStyle(.secondary)
      }.font(.callout).padding(.horizontal, 18).frame(height: 36).background(.white)
    }.background(cream).frame(minWidth: 1020, minHeight: 690).preferredColorScheme(.light)
      .onChange(of: s.destination) { _, new in
        s.capturing = false
        if new == .review { s.page.web.pauseAllMediaPlayback(completionHandler: nil) }
      }
      .sheet(isPresented: $s.configuring) { CodexSettings(s: s) }
      .alert("清空工作区？", isPresented: $clear) {
        Button("取消", role: .cancel) {}
        Button("清空", role: .destructive) { s.clearWorkspace() }
      } message: {
        Text("将清除搜索词、识别内容和草稿。平台会话与授权设置单独管理。")
      }
  }
}
