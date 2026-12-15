import AppKit

@main
struct Checks {
    @MainActor
    static func main() throws {
        _ = NSApplication.shared
        let store = Store()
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
        precondition(Site.red.search("abc&123 #")?.absoluteString.hasSuffix("abc%26123%20%23") == true)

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
}
