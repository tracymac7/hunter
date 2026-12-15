import SwiftUI
import AppKit

let accent = Color(red:0.005,green:0.39,blue:0.33)
let cream = Color(red:0.965,green:0.97,blue:0.953)
let ink = Color(red:0.06,green:0.19,blue:0.18)
let terms=["眼镜夹头 求推荐","大头 加宽镜框 哪里买","眼镜总宽 155mm","镜框停产 找不到同款","按旧框尺寸定做镜架","镜架下滑 鼻托怎么办","小脸 哪里配镜框","镜腿太短 能加长吗","镜框按图定制"]
let samples="""
想定制一副155mm宽的镜框，预算800元，能做吗？
原来的眼镜框停产了，有没有办法按照之前的尺寸再做一副？
眼镜一直往下滑，是鼻托的问题吗？
大头戴什么镜框才合适？镜架总宽怎么量，有教程吗？
我戴这副眼镜老是夹头。
镜架断了，后来已经配好了，谢谢。
厂家直销加宽镜架，欢迎咨询！
眼镜好漂亮，收藏了。
"""
func copyText(_ value:String){
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(value,forType:.string)
}
func visit(_ url:URL) {
    let ego=URL(fileURLWithPath:"/Applications/ego lite.app")
    let chrome=URL(fileURLWithPath:"/Applications/Google Chrome.app")
    let ws=NSWorkspace.shared
    if FileManager.default.fileExists(atPath:ego.path) {
        ws.open([url],withApplicationAt:ego,configuration:.init()){ _,error in
            if error != nil {DispatchQueue.main.async{
                let alert=NSAlert();alert.messageText="Ego Lite 未能打开链接，将用 Chrome 打开。";alert.runModal()
                ws.open([url],withApplicationAt:chrome,configuration:.init(),completionHandler:nil)
            }}
        }
    } else if FileManager.default.fileExists(atPath:chrome.path) {
        ws.open([url],withApplicationAt:chrome,configuration:.init(),completionHandler:nil)
    } else {ws.open(url)}
}
@MainActor final class Store:ObservableObject {
    @Published var site:Site = .red
    @Published var origin:Origin = .comment
    @Published var searchWord=terms[0]
    @Published var raw=""
    @Published var link=""
    @Published var stage:Stage = .reply
    @Published var entries:[Entry]=[]
    @Published var info="粘贴文字或识别截图，仅在本机处理。"
    @Published var busy=false
    let engine=Engine()
    func count(_ s:Stage)->Int {entries.filter{$0.stage==s}.count}
    func loadSamples() {
        link="";origin = .comment;raw=samples;run()
    }
    func run() {
        let url=site.source(link)
        guard link.trim.isEmpty || url != nil else{info="原帖地址需为当前平台的 HTTPS 链接，或留空。";return}
        let rows=raw.components(separatedBy:.newlines).map{$0.trim}.filter{!$0.isEmpty}
        guard !rows.isEmpty && rows.count<=250 else{info="每次处理 1 至 250 行，一行只保留一个人的完整问题。";return}
        var known = Set(entries.map{$0.key}),added=0,dupes=0,skipped=0
        var first:Stage?=nil
        for line in rows{
            if !known.insert(Entry.key(site,url,line)).inserted {dupes+=1;continue}
            guard let e=engine.judge(line,site:site,origin:origin,url:url) else {skipped+=1;continue}
            if first==nil || e.stage == .reply || (e.stage == .watch && first == .skip) {first=e.stage}
            entries.append(e); added+=1
        }
        entries.sort{$0.rank>$1.rank}
        if let f=first {stage=f}
        raw="";link=""
        info="新增 \(added) 条，去重 \(dupes) 条，跳过疑似敏感或长度异常文本 \(skipped) 条。"
    }
    func addText(_ text:String) {
        if !raw.isEmpty {raw+="\n"}
        raw+=text
    }
    func recognize(_ data:Data) {
        guard !busy else{return}
        guard data.count<60_000_000 else{info="截图较大，请先裁掉无关区域。";return}
        busy=true;info="正在本机识别截图文字…"
        Task {
            let output = await Task.detached { try? Engine.ocr(data) }.value
            busy=false
            guard let text=output,!text.trim.isEmpty else {info="未识别到文字，请换清晰截图或粘贴文本。";return}
            addText(text);info="请删除昵称和界面文字，合并同一评论的换行，再筛选。"
        }
    }
    func paste(){
        let pb=NSPasteboard.general
        if let d=pb.data(forType:.png) ?? pb.data(forType:.tiff) {recognize(d)}
        else if let t=pb.string(forType:.string){addText(t);info="已粘贴。请按一条发言一行整理。"}
        else {info="剪贴板里没有图片或文字。"}
    }
    func choose(){
        let panel=NSOpenPanel();panel.allowedContentTypes=[.png,.jpeg,.heic,.tiff];panel.allowsMultipleSelection=false
        if panel.runModal() == .OK,let loc=panel.url,let d=try? Data(contentsOf:loc) {recognize(d)}
    }
}
struct Piece:View {
    @Binding var entry:Entry
    @ObservedObject var store:Store
    private var guide:Binding<Bool> { Binding(get:{entry.draft.contains(entry.guideText)},set:{on in
        let extra=entry.guideText
        if on && !entry.draft.contains(extra) {entry.draft+=extra}
        else if !on {entry.draft=entry.draft.replacingOccurrences(of:extra,with:"")}
    }) }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text(entry.topic?.rawValue ?? "其他").font(.system(size:12,weight:.bold)).foregroundStyle(accent).padding(.horizontal,8).padding(.vertical,4).background(accent.opacity(0.09)).cornerRadius(5)
                Text(entry.site.rawValue+" · "+entry.origin.rawValue).foregroundStyle(.secondary)
                Spacer()
                Text(entry.reason).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(entry.line).font(.system(size:15,weight:.medium)).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            if entry.stage == .reply {
                TextField("写下你确认过的答复",text:$entry.draft,axis:.vertical).lineLimit(2...7).textFieldStyle(.plain).font(.body).lineSpacing(4).padding(10).background(cream).cornerRadius(7)
                if let t=entry.topic,entry.canMentionGuide {
                    Toggle("确认可回应资料请求，我做定制且主页有《"+t.guide+"》",isOn:guide).font(.callout)

                }
                Text(entry.origin == .post ? "在求助原帖下答疑。涉及自家服务时说明身份。" : "回复提出问题的那条评论，先核对上下文和是否已解决。").font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                if entry.stage == .reply {
                    Button(entry.url == nil ? "复制草稿" : "复制并打开原帖"){
                        copyText(entry.draft);store.info="已复制，请回到平台检查内容后手动发布。";if let u=entry.url{visit(u)}
                    }.buttonStyle(.borderedProminent).tint(accent).disabled(entry.draft.trim.isEmpty)
                }else if let u=entry.url {Button("打开原帖"){visit(u)}}
                Spacer()
                if entry.stage != .skip && entry.stage != .done {Button("忽略"){entry.stage = .skip}}
                if entry.stage == .reply {Button("标为已处理"){entry.stage = .done}}
                else if entry.stage == .watch || !entry.draft.isEmpty {
                    Button("转入待答疑"){entry.stage = .reply; store.stage = .reply}
                }
            }.controlSize(.regular)
        }.padding(16).background(.white,in:RoundedRectangle(cornerRadius:12))
        .overlay(RoundedRectangle(cornerRadius:12).stroke(ink.opacity(0.09)))
    }
}
struct Desk:View {
    @ObservedObject var s:Store
    @State private var clear=false
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:12) {
                Image(systemName:"eyeglasses").font(.system(size:26,weight:.medium)).foregroundStyle(accent)
                Text("镜架定制 · 公开答疑").font(.title2.bold())
                Spacer()
                Text(s.engine.model == nil ? "本地规则模式" : "本地语义模型 + 规则").font(.callout).foregroundStyle(accent)
                Button("载入示例"){s.loadSamples()}.disabled(s.busy || !s.raw.trim.isEmpty || !s.link.trim.isEmpty)
                Button("清空"){clear=true}.disabled(s.busy)
            }.padding(.horizontal,22).frame(height:60).background(.white)
            Divider()
            HStack(alignment:.top,spacing:0){
                VStack(alignment:.leading,spacing:13) {
                    Text("1　查找求助内容").font(.headline)
                    Picker("",selection:$s.site){ForEach(Site.allCases){t in Text(t.rawValue).tag(t)}}.pickerStyle(.segmented).labelsHidden()
                    HStack {
                        TextField("输入需求关键词",text:$s.searchWord).textFieldStyle(.roundedBorder)
                        Menu("词库"){ForEach(terms,id:\.self){w in Button(w){s.searchWord=w}}}.frame(width:70)
                    }
                    HStack{
                        Button("打开"+s.site.rawValue+"搜索"){if let u=s.site.search(s.searchWord){visit(u)}}.buttonStyle(.borderedProminent).tint(accent).disabled(s.searchWord.trim.isEmpty)
                        Button("复制关键词"){copyText(s.searchWord);s.info="可切到手机或平台客户端搜索。"}
                    }
                    Text("优先看新求助帖和热门作品下的新提问。搜索页受登录状态影响，打不开时用客户端搜。").foregroundStyle(.secondary).font(.callout).fixedSize(horizontal:false,vertical:true)
                    Divider()
                    Text("2　整理一篇作品下的发言").font(.headline)
                    Picker("来源",selection:$s.origin){ForEach(Origin.allCases){m in Text(m.rawValue).tag(m)}}.labelsHidden()
                    TextField("原帖链接（可选）",text:$s.link).textFieldStyle(.roundedBorder)
                    HStack {
                        Button("粘贴截图或文字"){s.paste()}
                        Button("选择截图"){s.choose()}
                    }.disabled(s.busy)
                    TextEditor(text:$s.raw).font(.system(size:14)).lineSpacing(4).padding(6).frame(minHeight:92).background(.white).overlay(RoundedRectangle(cornerRadius:6).stroke(.gray.opacity(0.35)))
                    Text("每行一条完整发言。只处理允许使用的内容，删掉昵称、联系方式、健康资料及无关文字。").foregroundStyle(.secondary).font(.callout).fixedSize(horizontal:false,vertical:true)
                    Button{ s.run() } label:{ Text("筛选需求并起草回复").frame(maxWidth:.infinity) }.controlSize(.large).buttonStyle(.borderedProminent).tint(accent).disabled(s.busy || s.raw.trim.isEmpty)
                }.padding(20).frame(width:330).background(.white)
                Divider()
                VStack(alignment:.leading,spacing:14) {
                    HStack {
                        Text("3　复核公开回复").font(.headline)
                        Spacer()
                        Text("不发私信 · 不自动发布").font(.callout).foregroundStyle(.secondary)
                    }
                    Picker("",selection:$s.stage){ForEach(Stage.allCases){st in Text(st.rawValue+"  "+String(s.count(st))).tag(st)}}.labelsHidden().pickerStyle(.segmented)
                    if s.count(s.stage)==0 {
                        Spacer()
                        VStack(spacing:12){
                            Image(systemName:"bubble.left.and.text.bubble.right").font(.system(size:34)).foregroundStyle(accent)
                            Text(s.entries.isEmpty ? "先看看哪些问题值得回答" : "这组暂时没有内容").font(.title3.bold())
                            Text(s.entries.isEmpty ? "载入 8 条虚构示例，或在左边粘贴评论。":"切换分组或导入新的讨论。").foregroundStyle(.secondary)
                            if s.entries.isEmpty{Button("体验示例"){s.loadSamples()}.disabled(s.busy || !s.raw.trim.isEmpty || !s.link.trim.isEmpty)}
                        }.frame(maxWidth:.infinity);Spacer()
                    } else {
                        ScrollView {
                            LazyVStack(spacing:12) {
                                ForEach($s.entries){$entry in
                                    if entry.stage==s.stage {Piece(entry:$entry,store:s)}
                                }
                            }.padding(1)
                        }.id(s.stage)
                    }
                }.padding(20)
            }
            Divider()
            HStack {
                Text(s.info).lineLimit(2)
                Spacer()
                Text("仅本次会话 · 退出后清空").foregroundStyle(.secondary)
            }.font(.callout).padding(.horizontal,18).frame(height:38).background(.white)
        }.foregroundStyle(ink).background(cream).frame(minWidth:990,minHeight:735).preferredColorScheme(.light)
        .alert("清空本次内容和所有草稿？",isPresented:$clear) {
            Button("取消",role:.cancel){}
            Button("清空",role:.destructive){s.raw="";s.link="";s.entries=[];s.stage = .reply;s.info="已清空。"}
        }
    }
}
