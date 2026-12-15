import Foundation
import NaturalLanguage
import AppKit
import Vision

enum Site: String, CaseIterable, Identifiable {
    case red = "小红书", dy = "抖音"
    var id:String { rawValue }
    func search(_ word:String) -> URL? {
        let q=word.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !q.isEmpty, let escaped=q.addingPercentEncoding(withAllowedCharacters:CharacterSet(charactersIn:"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) else{return nil}
        return URL(string: self == .red ? "https://www.xiaohongshu.com/search_result?keyword="+escaped : "https://www.douyin.com/search/"+escaped)
    }
    var startPage: URL {
        URL(string: self == .red ? "https://www.xiaohongshu.com/explore" : "https://www.douyin.com/")!
    }
    func allows(_ url: URL) -> Bool {
        guard url.scheme?.lowercased()=="https", let h=url.host?.lowercased(),
              url.user == nil, url.password == nil, url.port == nil else { return false }
        let domains = self == .red ? ["xiaohongshu.com","xhslink.com"] : ["douyin.com","iesdouyin.com"]
        return domains.contains { h == $0 || h.hasSuffix("." + $0) }
    }
    func isWork(_ url: URL) -> Bool {
        guard allows(url) else {return false}
        let h = url.host?.lowercased() ?? ""
        if self == .red {
            return (["www.xiaohongshu.com","xiaohongshu.com"].contains(h)
                && url.path.has("^/(explore|discovery/item|search_result)/[a-z0-9]{12,36}/?$"))
                || (["www.xhslink.com","xhslink.com"].contains(h) && url.path.has("^/(a/)?[a-z0-9_-]{5,48}/?$"))
        }
        return (["www.douyin.com","douyin.com","www.iesdouyin.com"].contains(h)
            && url.path.has("^/(share/)?(video|note)/[0-9]{3,30}/?$"))
            || (h=="v.douyin.com" && url.path.has("^/[a-z0-9_-]{5,48}/?$"))
    }
    func source(_ raw:String) -> URL? {
        guard let u=URL(string:raw.trim), allows(u),
              let components=URLComponents(url:u,resolvingAgainstBaseURL:false) else{return nil}
        let fields=components.queryItems ?? []
        let forbidden = ["code","token","auth","access_token","state","refresh_token","authorization"]
        guard !fields.contains(where:{forbidden.contains($0.name.lowercased())}), u.fragment == nil else{return nil}
        if self == .dy, u.host == "www.douyin.com",
           let modal=fields.first(where:{$0.name == "modal_id"})?.value, modal.has("^[0-9]{10,24}$") {
            return URL(string:"https://www.douyin.com/video/"+modal)
        }
        return isWork(u) ? u : nil
    }
}
enum Origin: String, CaseIterable, Identifiable {
    case post="求助原帖", comment="他人作品下的评论", own="自家作品下的评论"
    var id: String { rawValue }
}
enum Stage: String, CaseIterable, Identifiable {
    case reply="待答疑", watch="待核对", skip="已过滤", done="已处理"
    var id:String {rawValue}
}
enum Topic:String, CaseIterable {
    case width="镜架宽度", old="旧框重做", slide="下滑与鼻托", style="按需定制", size="镜腿与小码"
    var examples:[String] {
        switch self {
        case .width: return ["眼镜镜腿夹头，想买加宽镜框","两边勒得难受，有没有更宽的眼镜架","镜框太窄，太阳穴被卡住了"]
        case .old: return ["原来的镜架停产了，可以按原样做一副吗","之前戴的眼镜坏了，哪里能买到完全一样的镜框","镜框断了能不能保留旧尺寸重新定做"]
        case .slide: return ["眼镜总往下掉，想调整鼻托","鼻梁托不住眼镜怎么解决"]
        case .style: return ["想按图纸做一副个性化的眼镜，想问价格","有没有可以定制材质和颜色的镜架"]
        case .size: return ["有没有成人小码窄镜框","镜腿长度不够，需要加长的镜腿"]
        }
    }
    var guide:String {
        switch self {
        case .width:return "镜架总宽怎么量"
        case .old:return "旧框重做前要确认的三件事"
        case .slide:return "鼻托结构对比"
        case .style:return "镜架定制流程"
        case .size:return "选镜架先看哪些尺寸"
        }
    }
}
struct Entry:Identifiable {
    let id=UUID()
    let site:Site,origin:Origin,url:URL?,line:String,reason:String,topic:Topic?,rank:Int
    var stage:Stage,draft:String
    var canMentionGuide:Bool {
        guard topic != nil && !draft.isEmpty else {return false}
        let wantGuide = line.has("怎么量|怎样量|如何量|案例|示范|哪里看|对比图|看图|看下过程|有教程吗")
        return wantGuide && (origin == .own || line.has("求教程|求案例|求商家|商家可以|有案例吗|有案例的|求对比图|求个教程|有教程吗"))
    }
    var guideText:String {
        guard let t=topic else{return ""}
        return " 我做镜架定制，主页有《"+t.guide+"》，可以对照看看。"
    }
    var key:String { Self.key(site,url,line) }
    static func key(_ site:Site,_ url:URL?,_ line:String)->String {
        site.rawValue+"|"+(url?.path ?? "")+"|"+line.replacingOccurrences(of:"[\\s，,！!。？?]+",with:"",options:.regularExpression)
    }
}
extension String {
    func has(_ pattern:String)->Bool { range(of:pattern,options:[.regularExpression,.caseInsensitive]) != nil }
    var trim:String {trimmingCharacters(in:.whitespacesAndNewlines)}
}
struct Engine {
    let model=NLEmbedding.sentenceEmbedding(for:.simplifiedChinese)
    let privateText="1[3-9](?:[ -]?[0-9]){9}|[[:alnum:]_.+-]+@[[:alnum:].-]+|微信号|加我微信|验光单|处方|散光|近视.{0,4}度|眼病|手术|未成年|小学生|我家孩子|[0-9]+岁|身份证|病历|人脸|瞳距|电话是|https?://|@[A-Za-z0-9一-龥]"
    func nearest(_ line:String)->(Topic,Double)? {
        guard let m=model,line.count>=6 else{return nil}
        return Topic.allCases.map{ t -> (Topic,Double) in
            (t,t.examples.map{m.distance(between:line,and:$0)}.min() ?? 2)
        }.min{$0.1<$1.1}
    }
    func judge(_ line:String,site:Site,origin:Origin,url:URL?)->Entry? {
        let s=line.trim.applyingTransform(StringTransform("Traditional-Simplified"),reverse:false) ?? line.trim
        if s.count<2 || s.count>300 || s.has(privateText) {return nil}
        func result(_ state:Stage,_ reason:String,_ t:Topic?=nil,_ rank:Int=0,_ draft:String="")->Entry{
            Entry(site:site,origin:origin,url:url,line:s,reason:reason,topic:t,rank:rank,stage:state,draft:draft)
        }
        if s.has("勿扰|勿联系|勿回复|勿推销|不再需要|别再联系|别联系|不要联系|别回复|不要回复|不想买|不考虑|不需要|谢绝|不要广告|别打广告|不用了|不买了|别推销|拒绝|不想定制") {return result(.skip,"明确拒绝或没有购买需求")}
        if s.has("已(经)?[^没未不]{0,4}(买到|找到|买了|定了|解决|配到|配好了|下单)|后来买到了|问题解决|找到同款了|不用推荐|已入手") {return result(.skip,"需求可能已解决")}
        if s.has("厂家直|工厂直|批发|招商|本店|我家有|来我店|找我做|找我买|点我|看我主页|我们家|欢迎咨询|点击|促销|团购|领券|带货|包邮|上新|全网最低|可接单|联系我|私我|私聊我|我们专做|我们做|安利给|需要的扣") {return result(.skip,"商家供给或推广信息")}
        if s.has("只(是|想|要|用)?.{0,4}(维修|修理|换螺丝|修一下|修好|换鼻托)|只配镜片|单配镜片") {return result(.skip,"维修或镜片需求不匹配")}
        if s.has("^(展开|收起|置顶|作者|回复|赞|关注|[0-9]+(小时前|天前|分钟前))") || s.has("^(好看|好漂亮|好棒|真不错|好帅|收藏了|谢谢|喜欢|蹲|求同款|同问|求推荐)[！!。？? ]*$") {return result(.skip,"界面文字或缺少明确问题")}
        let eyewear=s.has("眼镜|镜架|镜框|镜腿|镜片|鼻托|镜圈|镜臂|旧框|原框|配镜|框宽|镜宽|夹头|夹脸|夹耳|镜脚|大头戴")
        if s.has("收藏了|太好看了|真好看|好漂亮") && !s.has("吗|求推荐|[？?]|哪[家里]|想(买|做)") {return result(.skip,"只有称赞，没有求助")}
        let quoted=s.has("有[人个].{0,4}问我|朋友说|他说|她说|客户说|我来教|推荐给大家|教程|分享一下|测评|攻略")
        if quoted && !s.has("有教程吗|求教程|哪里有教程") {return result(.watch,"转述或分享，先确定谁在提问")}
        let direct:Topic?
        if s.has("停产|旧框|旧镜|原框|原来.{0,4}框|同款|断了|原样|复刻|照着.{0,3}做|以前的框|买不到一样") {direct = .old}
        else if s.has("下滑|往下.{0,2}(掉|滑)|老掉|鼻托|鼻梁|压鼻|碰脸颊|滑落") {direct = .slide}
        else if s.has("小脸|小号|小码|太宽|镜腿.{0,4}(短|长)|加长|太大|太松|窄款") {direct = .size}
        else if s.has("夹头|夹脸|夹耳|大脸|宽脸|大头|头大|加宽|总宽|框宽|镜宽|镜架宽|镜框宽|太阳穴|太窄|勒头|勒得|宽一点|宽一些|[0-9]{3} ?(mm|毫米)") {direct = .width}
        else if s.has("定[做制]|订[做制]|按图|来图|配色|改色") {direct = .style}
        else {direct=nil}
        if !eyewear {
            if direct != nil && s.has("想要|想做|哪里|能不能|预算|有吗|可以吗|多少|能做|求推荐|怎么办") {return result(.watch,"需要核对上文是否在说眼镜",direct)}
            return result(.skip,"缺少镜架相关证据")
        }
        if direct == nil && s.has("多少钱|报价|多少(元|钱)") {return result(.watch,"只有泛询价，先确认是否在问定制")}
        let semantic = direct == nil ? nearest(s) : nil
        let match:Topic? = direct ?? (semantic.map{$0.1<0.29 ? $0.0 : nil} ?? nil)
        let asks=s.has("谁能|有没有|有教程吗|哪里|哪儿|哪家|求推荐|求助|求个|怎样量|如何量|量哪里|可以.{0,10}吗|能.{0,12}吗|怎么办|能不能|怎么(选|买|找|量|定|办|配|解决|做)|请问|多少钱|价位|报价|要多久|几天|预算|想(找|定|订|配|做|换|买)|希望.{0,6}定|能接|有推荐|有店|能做|谁家|求购|吗[？?]?$")
        guard let t=match, asks else{return result(.watch,asks ? "问题较泛，先核实定制需求" : "只描述了情况，未明确求助",match)}
        let specifics=s.has("预算|多少钱|报价|几天|交期|多久|[0-9]{2,4} ?(mm|毫米|元|块)|能接|想定|想订|想做|想配")
        var draft:String
        switch t {
        case .width:
            if s.has("[0-9]{3} ?(mm|毫米)") {
                draft="你提到的宽度是从镜框最左侧量到最右侧的总宽吗？如果是，找商家时可以请对方再核一下两边镜腿内侧的间距。"
            } else {
                draft="夹头的话，建议先量一副戴着舒服的旧镜架，比较两侧镜腿内侧的间距。只看镜腿上标的镜片宽度，可能选到同样夹头的款。"
            }
        case .old: draft="如果还留着旧框，可以先记下镜腿内侧的型号和尺寸。找不到原款时，最想保留的是外形还是戴起来的松紧？这两种需求要核对的尺寸不同。"
        case .slide: draft="先看看目前用的是一体式鼻托，还是有两片独立的小鼻托？可以让门店先检查能否调整现有镜架，再决定要不要重做。"
        case .size: draft=s.has("镜腿|加长") ? "可以先对照戴着舒服的旧镜架，看看镜腿长度和弯折位置分别差多少。你想改的是长度还是耳后的弯折位置？" : "如果现成镜框偏大，建议分别对比镜框总宽和两边镜腿内侧间距。你遇到的是两侧太松，还是镜框轮廓太大？"
        case .style: draft="定制前可以先分清哪些必须保留，哪些可以调整。你更在意尺寸、轮廓，还是材质和颜色？"
        }
        if s.has("预算|多少钱|报价|价位|多少(元|钱)") {
            draft=s.has("预算") ? "先把镜架和镜片分开问价，比较起来会更准确。你说的预算是只算镜架，还是也要包含镜片？" : "想了解单独做镜架的价格，还是包含镜片的总价？这两部分分开比价会更清楚。"
            if t == .width && s.has("[0-9]{3} ?(mm|毫米)") {draft="定做前先确认一下，这个尺寸指镜架最外侧的总宽吗？报价时也要区分单做镜架和含镜片两种情况。"}
        }
        if s.has("交期|多久|几天|能拿到") && !s.has("预算|多少钱|报价") {draft="交期要看是否需要重新打样。你希望哪天之前拿到成品？确认时可以把打样、制作和寄送时间分开问清楚。"}
        if t == .width && s.has("怎么量|怎样量|如何量|量哪里") {
            draft="把旧镜架正面朝上，尺子横着对齐镜框最外侧的左右两端，记下毫米数。这个数是总宽，别把镜片宽度当成总宽。"
        }
        let reason=(direct == nil ? "语义模型建议，需核对主题" : "有明确求助")+(specifics ? "，含交易条件" : "")
        return result(.reply,reason,t,(specifics ? 2 : 1)+(direct != nil ? 1 : 0),draft)
    }
    static func ocr(_ data:Data)throws ->String {
        let req=VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.recognitionLanguages=["zh-Hans","en-US"]
        req.usesLanguageCorrection=true
        req.customWords=["旧镜框","旧镜架","加宽镜框","镜腿","鼻托","镜框","镜架","夹头","镜架总宽","加宽"]
        try VNImageRequestHandler(data:data,options:[:]).perform([req])
        return (req.results ?? []).compactMap{$0.topCandidates(1).first?.string}.joined(separator:"\n")
    }
}
