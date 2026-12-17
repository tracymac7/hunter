import AppKit

@main
struct Checks {
    @MainActor
    static func main() throws {
        _ = NSApplication.shared
        try checkSearch()
        let store = Store()
        store.useAI = false
        store.raw="测试内容"
        store.switchPlatform(.dy)
        precondition(store.raw.isEmpty)
        store.switchPlatform(.red)
        precondition(store.raw=="测试内容")
        store.clearWorkspace()
        store.loadSamples()
        precondition(store.count(.reply) == 4)
        precondition(store.count(.skip) == 3)
        precondition(store.count(.watch) == 1)
        store.loadSamples()
        precondition(store.entries.count == 8, "Repeated imports must not duplicate entries")
        precondition(store.entries.filter { $0.canMentionGuide }.count == 1)
        precondition(store.entries.allSatisfy { !$0.draft.contains("主页") })

        precondition(Site.red.source("https://www.xiaohongshu.com.example.org/post") == nil)
        precondition(Site.dy.source("javascript:alert(1)") == nil)
        precondition(Site.dy.source("https://www.douyin.com/video/123") != nil)
        precondition(!Site.red.allows(URL(string: "http://www.xiaohongshu.com/search_result?keyword=test")!))

        let cases: [(String, Stage?)] = [
            ("旧镜框停产了，请勿联系", .skip),
            ("镜框哪里能定制？已解决", .skip),
            ("原来眼镜架停产了，想做一副一样的，有店推荐吗？", .reply),
            ("眼镜夹头，广告勿扰", .skip),
            ("请不要联系。眼镜夹头怎么办？", .skip),
            ("我只想修一下眼镜", .skip),
            ("眼镜夹头怎么办，已经解决了", .skip),
            ("眼镜加宽，工厂直销", .skip),
            ("眼镜夹头不知道怎么处理", .watch),
            ("155mm有吗", .watch),
            ("可以看一下我的验光单吗", nil),
            ("眼镜多少钱 13" + String(repeating: "0", count: 9), nil),
            ("哪里有镜架，做一副多少钱？", .watch),
            ("眼镜宽度怎么量，有教程吗？", .reply),
            ("有没有能按图定做眼镜的", .reply),
            ("想买一副碗筷", .skip),
            ("我这副眼镜戴了很久，坏了还能找人做吗？", .reply)
        ]
        for (text, expected) in cases {
            let entry = store.engine.judge(text, site: .red, origin: .comment, url: nil)
            precondition(entry?.stage == expected, "Unexpected classification for \(text)")
            precondition(entry?.draft.contains("主页") != true)
        }

        store.raw = "这条镜架太窄了，\n有没有能做一副更宽眼镜的？"
        store.run()
        precondition(store.entries.count == 10, "Separate lines must stay separate")
        precondition(store.entries.contains { $0.line == "这条镜架太窄了，" && $0.stage == .watch })

        // OCR results can differ by OS. Check the outcome rather than each character.
        let size = NSSize(width: 1200, height: 245)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        let style: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 35), .foregroundColor: NSColor.black
        ]
        ("眼镜总是夹头，有没有加宽的镜框？" as NSString).draw(
            at: NSPoint(x: 25, y: 160), withAttributes: style)
        ("旧镜框停产了，哪里可以按尺寸做一副？" as NSString).draw(
            at: NSPoint(x: 25, y: 70), withAttributes: style)
        image.unlockFocus()
        guard let data = image.tiffRepresentation else { fatalError("Missing test image") }
        store.raw = try Engine.ocr(data)
        store.entries = []
        store.run()
        precondition(store.count(.reply) == 2, "Both questions should be recognized")
        print("Passed sample, classification, deduplication, URL and OCR checks.")
    }

    static func checkSearch() throws {
        precondition(!Site.red.allows(URL(string:"https://www.xiaohongshu.com.example.org/")!))
        precondition(!Site.dy.allows(URL(string:"douyin://video/123")!))
        precondition(!Site.dy.allows(Site.red.startPage))
        precondition(Site.red.storeID != Site.dy.storeID)
        precondition(Site.dy.source("https://www.douyin.com/jingxuan?modal_id=123456789012")?.path == "/video/123456789012")
        precondition(Site.dy.source("https://www.douyin.com/video/123456?code=example") == nil)
        precondition(Site.red.source("https://www.xiaohongshu.com/login") == nil)
        precondition(Site.red.source("https://www.xiaohongshu.com/explore/123456789012345678901234") != nil)
        let output=Data("""
        {"keywords":["大头眼镜"," 大头眼镜 ","加宽镜架","https://example.org/"],"pages":[
          {"title":"案例","url":"https://www.douyin.com/video/123456789012?other=123"},
          {"title":"同一作品","url":"https://www.douyin.com/video/123456789012"},
          {"title":"无关域名","url":"https://example.org/"},
          {"title":"错误类型","url":"https://www.douyin.com/search/hello"}
        ]}
        """.utf8)
        let plan=try SearchPlan.decode(output,site:.dy)
        precondition(plan.terms == ["大头眼镜","加宽镜架"])
        precondition(plan.pages.count==1 && plan.pages.first?.url.query==nil)
        let empty=try? SearchPlan.decode(Data("{}".utf8),site:.red)
        precondition(empty == nil)
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer{try? FileManager.default.removeItem(at:folder)}
        let runner=folder.appendingPathComponent("codex")
        let fixture = #"""
        #!/bin/sh
        set -eu
        test "$1" = --search
        test -n "$CODEX_API_KEY"
        test -d "$CODEX_HOME"
        test "$CODEX_HOME" -ef "$PWD/isolated"
        test -z "${OPENAI_API_KEY-}"
        test -s schema.json
        grep -q '镜架' || exit 1
        printf '%s' '{"keywords":["镜架夹头"],"pages":[]}' > result.json
        """#
        try Data(fixture.utf8).write(to:runner)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:runner.path)
        let dummy = "sk-" + UUID().uuidString
        let query=CodexQuery(program:runner.path,apiKey:dummy,site:.red,topic:"镜架")
        precondition(!query.prompt.contains(dummy))
        precondition(!query.arguments(in:folder).joined().contains(dummy))
        precondition(query.environment(in:folder)["CODEX_API_KEY"]==dummy)
        let cliPlan=try query.run(timeout:5)
        precondition(cliPlan.terms == ["镜架夹头"])
        let existing=CodexQuery(program:runner.path,apiKey:nil,site:.red,topic:"镜架")
        precondition(existing.environment(in:folder)["CODEX_API_KEY"]==nil)
        let invalid=CodexQuery(program:runner.path,apiKey:nil,site:.red,topic:dummy)
        do { try invalid.validate();preconditionFailure("The topic must not contain a secret") }
        catch CLIProblem.topic {}
        try Data("#!/bin/sh\nexec /bin/sleep 3\n".utf8).write(to:runner)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:runner.path)
        do { _=try query.run(timeout:0.2);preconditionFailure("Expected timeout") }
        catch CLIProblem.timeout {}
    }
}
