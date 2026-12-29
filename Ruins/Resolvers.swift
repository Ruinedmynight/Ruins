import Foundation
import CryptoKit
#if os(iOS)
@preconcurrency import WebKit
#endif

struct MediaAction:Codable,Hashable {
    var site:BoxSite?
    let flag:String
    let raw:String
    var web=false
    var key:String {
        let data=Data(((site?.id ?? "")+"\n"+flag+"\n"+raw).utf8)
        return "ruins-action://play/"+data.base64EncodedString().replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"+",with:"-")
    }
}

private actor CatSessions {
    static let shared=CatSessions()
    private var sessions=[String:Task<Bool,Never>]()
    private var validUntil = [String: Date]()
    func invalidate(_ api: URL) { validUntil[api.absoluteString] = nil }
    func initialize(_ api:URL) async {
        let key=api.absoluteString
        if let expiry = validUntil[key], expiry > Date() { return }
        if let task=sessions[key] {_ = await task.value;return}
        let task=Task<Bool,Never>{
            do {
                var req=try await CatDevice.request(api.appendingPathComponent("init"))
                req.httpMethod="POST"
                req.timeoutInterval=8
                req.setValue("application/json",forHTTPHeaderField:"Content-Type")
                req.httpBody=Data("{}".utf8)
                _=try await CatDevice.read(req)
                return true
            } catch {return false}
        }
        sessions[key]=task
        let success = await task.value
        sessions[key] = nil
        validUntil[key] = success ? Date().addingTimeInterval(300) : nil
    }
}
extension BoxSite {
    func expireSession() async {
        if plugin == "cat" && CatDevice.local(api) { await CatSessions.shared.invalidate(api) }
    }
    var engine:String {
        if plugin=="cat" {return CatDevice.local(api) ? "本机":"猫爪"}
        if plugin=="cms" {return "CMS"}
        if plugin=="drpy" {return "drpy"}
        if jar != nil {return "本地 JAR"}
        if let plugin {return plugin.hasPrefix("csp_") ? "JAR":"JS"}
        return type==0 ? "XML":type==1 ? "JSON":"T4"
    }
    var trustKey:String { "trusted:"+id }
    func rpc(_ op:String,wd:String="",pg:String="1",id:String="",flag:String="",filters:[String:String]=[:]) async throws->Data {
        var fields=["op":op,"wd":wd,"pg":pg,"id":id,"flag":flag,"site":plugin ?? "","ext":ext ?? ""]
        if op == "category" && !filters.isEmpty {
            fields["filters"] = String(decoding:try JSONSerialization.data(withJSONObject:filters),as:UTF8.self)
        }
        if plugin=="cat" {
            if CatDevice.local(api){await CatSessions.shared.initialize(api)}
            try Task.checkCancellation()
            if utility && op=="search" {throw Issue("此站点提供推送、账号或设置功能，不支持关键词搜索。")}
            let page=Int(pg) ?? 1
            var args=[String:Any]()
            switch op {
            case "search":args=["wd":wd,"key":wd,"keyword":wd,"pg":page,"page":page,"quick":false]
            case "category":args=["id":id,"tid":id,"page":page,"pg":page]
            case "detail":args=["id":id,"ids":[id]]
            case "play":args=["id":id,"flag":flag,"flags":[String]()]
            default:break
            }
            func post(_ method:String,_ extra:[String:Any]=[:]) async throws->Data {
                try Task.checkCancellation()
                var r=try await CatDevice.request(api.appendingPathComponent(method))
                r.httpMethod="POST"
                r.setValue("application/json",forHTTPHeaderField:"Content-Type")
                r.httpBody=try JSONSerialization.data(withJSONObject:args.merging(extra){_,new in new})
                if method.hasPrefix("home") || method=="category" {r.timeoutInterval=7}
                let data: Data
                do { data = try await CatDevice.read(r) }
                catch {
                    try Task.checkCancellation()
                    guard CatDevice.local(api) else { throw error }
                    let code = (error as? URLError)?.code
                    let transient = code == .networkConnectionLost || code == .cannotConnectToHost
                    let expired = code == .userAuthenticationRequired
                    guard transient || expired else { throw error }
                    await CatSessions.shared.invalidate(api)
                    try await Task.sleep(nanoseconds: 350_000_000)
                    await CatSessions.shared.initialize(api)
                    try Task.checkCancellation()
                    guard CatDevice.authorized(api) else { throw error }
                    data = try await CatDevice.read(r)
                }
                if data.isEmpty || data==Data("null".utf8) {
                    if ["search","home","homeVideo","homeVod"].contains(method) {return Data(#"{"list":[]}"#.utf8)}
                    throw Issue("站点未返回内容。")
                }
                return data
            }
            if op=="classes" {
                do { return try await post("home",["filter":true]) }
                catch {
                    try Task.checkCancellation()
                    guard error.localizedDescription.contains("HTTP 400") else { throw error }
                    return try await post("home")
                }
            }
            if op=="category" {return try await post("category",["tid":id,"filter":!filters.isEmpty,"extend":filters])}
            if op=="home" {
                for method in ["homeVod","home","homeVideo"] {
                    try Task.checkCancellation()
                    let data: Data
                    do { data = try await post(method) }
                    catch let error as URLError where error.code == .timedOut { break }
                    catch { continue }
                    if let items=try? BoxHit.decode(data,site:self),!items.isEmpty {return data}
                    if let root=try? JSONSerialization.jsonObject(with:data) as? [String:Any],
                       let classes=root["class"] as? [[String:Any]] {
                        for row in classes.prefix(3) {
                            guard let tid=row["type_id"],!BoxHit.str(tid).isEmpty else {continue}
                            if let raw=try? await post("category",["id":tid,"tid":tid,"page":page,"pg":page,"filter":false,"extend":[String:String]()]),
                               let hits=try? BoxHit.decode(raw,site:self),!hits.isEmpty {return raw}
                        }
                    }
                }
                throw Issue("这个站点没有可浏览的首页，请输入关键词搜索。")
            }
            if op=="play" {
                do {return try await post(op)}
                catch {
                    guard error.localizedDescription.contains("HTTP 404"),let direct=Catalog.web(id),
                          ["m3u8","mp4","mkv","flv","webm"].contains(direct.pathExtension.lowercased()) else {throw error}
                    return try JSONSerialization.data(withJSONObject:["url":direct.absoluteString])
                }
            }
            if op=="detail" {
                let one:Data
                do {one=try await post("detail")}
                catch {
                    try Task.checkCancellation()
                    if error.localizedDescription.contains("HTTP 400") || error.localizedDescription.contains("HTTP 500"){
                        return try await post("detail",["id":[id]])
                    }
                    throw error
                }
                if let rows=try? BoxHit.decode(one,site:self,fallbackID:id),rows.contains(where:{!$0.lines.isEmpty}) {return one}
                return try await post("detail",["id":[id]])
            }
            return try await post(op)
        }
        if engine=="JAR" {
            guard let saved=Vault.read("bridge.config"),let pair=try? JSONDecoder().decode([String].self,from:Data(saved.utf8)),pair.count==2,let endpoint=Catalog.web(pair[0]) else {throw Issue("请先在 TVBox 订阅中配置 Windows JAR 服务。")}
            var comp=URLComponents()
            comp.queryItems=fields.filter{$0.key != "ext"}.map{URLQueryItem(name:$0.key,value:$0.value)}
            var r=URLRequest(url:endpoint,timeoutInterval:20)
            r.httpMethod="POST"
            r.setValue("Bearer "+pair[1],forHTTPHeaderField:"Authorization")
            r.setValue("application/x-www-form-urlencoded",forHTTPHeaderField:"Content-Type")
            r.httpBody=Data((comp.percentEncodedQuery ?? "").replacingOccurrences(of:"+",with:"%2B").utf8)
            return try await Tracks.fetch(r)
        }
        #if os(iOS)
        if let jar {
            let bytes=try await Tracks.fetch(URLRequest(url:jar,timeoutInterval:14))
            guard bytes.count<=4000000 else {throw Issue("本地 JAR 上限 4 MB。")}
            fields["mode"]="jar"
            return try await WebSession.script(bytes.base64EncodedString(),at:jar,params:fields)
        }
        let source=try await Tracks.fetch(URLRequest(url:api,timeoutInterval:12))
        if let digest,Insecure.MD5.hash(data:source).map({String(format:"%02x",$0)}).joined() != digest {throw Issue("脚本已变化，请更新订阅后重试。")}
        guard source.count<=1_500_000,let script=String(data:source,encoding:.utf8) else {throw Issue("脚本需要为 1.5 MB 内的 UTF-8 文件。")}
        var scope=api
        if plugin=="drpy" || (script.contains("export default") && (script.contains("搜索") || script.contains("二级"))) || script.range(of:#"\brule\s*=\s*\{"#,options:.regularExpression) != nil {
            fields["mode"]="drpy"
            if let match=script.range(of:#"(?m)\bhost["']?\s*:\s*["']https?://[^'"\s]+"#,options:.regularExpression),
               let start=script[match].range(of:"http"),let u=BoxHit.link(String(script[start.lowerBound..<match.upperBound]),base:api) {scope=u}
        }
        fields["base"]=scope.absoluteString
        return try await WebSession.script(script,at:scope,params:fields)
        #else
        throw Issue("JS 站点仅在 iOS 客户端运行。")
        #endif
    }
    static func playbackChoices(_ data: Data, base: URL) -> [(url:URL, name:String)] {
        let object = try? JSONSerialization.jsonObject(with:data,options:.fragmentsAllowed)
        let dict = object as? [String:Any]
        let root = (dict?["data"] as? [String:Any]) ?? dict
        let alternate = root?["play_url"] ?? root?["playUrl"]
        let value: Any? = root?["url"] ?? root?["urls"] ?? alternate ?? dict?["data"]
        let fallback: Any = object ?? String(decoding:data,as:UTF8.self)
        let raw = value ?? fallback
        let rows = (raw as? [Any]) ?? [raw]
        var pending = ""
        var result = [(url:URL,name:String)]()
        var seen = Set<URL>()
        for row in rows.prefix(128) {
            let entry = row as? [String:Any]
            let address = BoxHit.str(entry?["url"] ?? entry?["src"] ?? row)
            let lower = address.lowercased()
            guard lower.hasPrefix("https://") || lower.hasPrefix("http://") || address.hasPrefix("/") || address.hasPrefix(".") else {
                pending = row is String && !address.contains("/") && address.count <= 48 ? address : ""
                continue
            }
            let title = BoxHit.str(entry?["name"] ?? entry?["quality"] ?? entry?["label"])
            let name = title.isEmpty ? pending : String(title.prefix(48))
            pending = ""
            guard let url = BoxHit.link(address,base:base), seen.insert(url).inserted else { continue }
            result.append((url,name))
        }
        return result
    }
    static func playbackOptions(_ data:Data,base:URL)->([URL],[String:String]) {
        let urls = playbackChoices(data,base:base).map { $0.url }
        guard let dict=try? JSONSerialization.jsonObject(with:data) as? [String:Any] else {return (urls,[:])}
        let root=(dict["data"] as? [String:Any]) ?? dict
        var headers=[String:String]()
        let values=root["header"] ?? root["headers"] ?? dict["header"] ?? dict["headers"]
        var fields=values as? [String:Any]
        if let text=values as? String,text.utf8.count<=4096 {fields=try? JSONSerialization.jsonObject(with:Data(text.utf8)) as? [String:Any]}
        if let h=fields {
            for (key,value) in h {
                let k=key.lowercased(),text=BoxHit.str(value)
                guard ["user-agent","referer"].contains(k),text.utf8.count<1024,!text.isEmpty,
                      text.rangeOfCharacter(from:.controlCharacters)==nil else {continue}
                if k=="referer" && Catalog.web(text)==nil {continue}
                headers[k]=text
            }
        }
        return (urls,headers)
    }
    static func playback(_ data:Data,base:URL) throws -> (URL,Bool) {
        let object=try? JSONSerialization.jsonObject(with:data,options:.fragmentsAllowed)
        let root=object as? [String:Any]
        let nested=root?["data"] as? [String:Any]
        guard let u = playbackChoices(data,base:base).first?.url else {throw Issue("未取得可播放的视频或网页地址。")}
        return (u,BoxHit.str(root?["parse"] ?? nested?["parse"])=="1" || ["htm","html","php","aspx"].contains(u.pathExtension.lowercased()))
    }
}
#if os(iOS)
@MainActor final class WebSession:NSObject,WKNavigationDelegate,WKScriptMessageHandlerWithReply {
    private var web:WKWebView?
    private var origin:URL
    private var source:String?
    private var params=[String:String]()
    private var continuation:CheckedContinuation<Data,Error>?
    private var deadline:Task<Void,Never>?
    private let network=URLSession(configuration:.ephemeral,delegate:NoRedirect(),delegateQueue:nil)
    private var calls=0
    private var started=false
    private init(origin:URL){self.origin=origin;super.init()}
    static func script(_ script:String,at api:URL,params:[String:String]) async throws->Data {
        let s=WebSession(origin:api)
        s.source=script;s.params=params
        return try await s.execute()
    }
    static func page(_ u:URL) async throws->[URL] {
        let s=WebSession(origin:u)
        let data=try await s.execute()
        return try JSONDecoder().decode([URL].self,from:data)
    }
    private func execute() async throws->Data {
        try Task.checkCancellation()
        return try await withTaskCancellationHandler(operation:{
            try await withCheckedThrowingContinuation { c in
                self.continuation=c
                let cfg=WKWebViewConfiguration()
                cfg.websiteDataStore = .nonPersistent()
                cfg.mediaTypesRequiringUserActionForPlayback = .all
                if self.source != nil {cfg.userContentController.addScriptMessageHandler(self,contentWorld:.page,name:"ruinsFetch")}
                let w=WKWebView(frame:CGRect(x:0,y:0,width:390,height:740),configuration:cfg)
                self.web=w;w.navigationDelegate=self
                self.deadline=Task { [weak self] in
                    do {try await Task.sleep(nanoseconds:18_000_000_000)} catch {return}
                    self?.finish(.failure(Issue("解析超时，请更换站点或线路。")))
                }
                if self.source != nil {
                    w.loadHTMLString("<!doctype html><meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; script-src 'unsafe-eval'; base-uri 'none'; form-action 'none'\"><body></body>",baseURL:nil)
                } else {w.load(URLRequest(url:self.origin,timeoutInterval:12))}
            }
        },onCancel:{Task { @MainActor in self.finish(.failure(CancellationError())) }})
    }
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
        if source != nil {decisionHandler(action.request.url?.scheme=="about" ? .allow:.cancel);return}
        guard let u=action.request.url,BoxHit.link(u.absoluteString,base:origin) != nil else {decisionHandler(.cancel);return}
        decisionHandler(.allow)
    }
    private func finish(_ result:Result<Data,Error>) {
        guard let c=continuation else {return}
        continuation=nil;deadline?.cancel();network.invalidateAndCancel()
        web?.configuration.userContentController.removeScriptMessageHandler(forName:"ruinsFetch",contentWorld:.page)
        web?.navigationDelegate=nil;web?.stopLoading();web=nil
        c.resume(with:result)
    }
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error){finish(.failure(error))}
    func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error){finish(.failure(error))}
    func webViewWebContentProcessDidTerminate(_ webView:WKWebView){finish(.failure(Issue("网页进程已停止。")))}
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {
        guard !started else {return};started=true
        Task { @MainActor in
            do {
                guard let file=Bundle.main.url(forResource:source==nil ? "Page":"Spider",withExtension:"js") else {throw Issue("解析模块缺失。")}
                let body=try String(contentsOf:file,encoding:.utf8)
                if let source {
                    webView.callAsyncJavaScript(body,arguments:["source":source,"payload":params],in:nil,in:.page) { [weak self] result in
                        switch result {
                        case .failure(let error): self?.finish(.failure(error))
                        case .success(let value):
                            guard let text=value as? String,text.utf8.count<=6_000_000 else {
                                self?.finish(.failure(Issue("脚本没有返回有效数据。")))
                                return
                            }
                            self?.finish(.success(Data(text.utf8)))
                        }
                    }
                } else {
                    for _ in 0..<18 {
                        guard continuation != nil else {return}
                        let array=try await webView.evaluateJavaScript(body) as? [String] ?? []
                        let urls=array.compactMap{BoxHit.link($0,base:origin)}
                        if !urls.isEmpty {finish(.success(try JSONEncoder().encode(urls)));return}
                        try await Task.sleep(nanoseconds:400_000_000)
                    }
                    throw Issue("页面没有提供 HTML5 视频地址，请尝试其他来源。")
                }
            } catch {finish(.failure(error))}
        }
    }
    func userContentController(_ controller:WKUserContentController,didReceive message:WKScriptMessage,replyHandler:@escaping (Any?,String?)->Void) {
        calls+=1
        guard source != nil,calls<=16,message.frameInfo.isMainFrame,
              let args=message.body as? [String:String],let raw=args["url"],
              let u=BoxHit.link(raw,base:origin),u.scheme==origin.scheme,u.host==origin.host,u.port==origin.port,
              let method=args["method"],["GET","POST"].contains(method) else {replyHandler(nil,"仅支持同源 GET/POST，每次最多 16 个请求。");return}
        var r=URLRequest(url:u,timeoutInterval:10)
        r.httpMethod=method
        if method=="POST" {
            let body=args["body"] ?? ""
            guard body.utf8.count<=65536 else {replyHandler(nil,"请求体过大");return}
            r.httpBody=Data(body.utf8)
            r.setValue(args["type"]=="application/x-www-form-urlencoded" ? "application/x-www-form-urlencoded":"application/json",forHTTPHeaderField:"Content-Type")
        }
        Task { @MainActor in
            do {
                let data=try await Tracks.fetch(r,client:network)
                replyHandler(["code":200,"content":String(decoding:data,as:UTF8.self)],nil)
            } catch {replyHandler(nil,error.localizedDescription)}
        }
    }
}
#endif
