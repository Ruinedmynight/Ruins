import Foundation
import CryptoKit
#if canImport(NodeMobile)
import NodeMobile
#endif

enum CatDevice {
    static let address="https://9280.kstore.vip/cat/index.js.md5"
    static let shellHash="ee8c6225a879de2066257aa2479853cb6496094bc37457d3f8c31961534028b5"
    static let bodyHash="e968227c48144340c1191ae929d6009f1d9f67d46f11db32c407fa63c7bbfdd4"
    static let source=URL(string:"https://oss4liview.moji.com/thd_file/2026/12/24/a4b4c053612689e189c086934e7d0ca9.jpg")!
    static let token=UUID().uuidString
    static let port:Int={
        let saved=UserDefaults.standard.integer(forKey:"cat.node.port")
        if (49152...64000).contains(saved) {return saved}
        let n=Int.random(in:49152...64000)
        UserDefaults.standard.set(n,forKey:"cat.node.port")
        return n
    }()
    static let config=URL(string:"http://127.0.0.1:\(port)/config")!
    static func local(_ url:URL)->Bool {
        url.host=="127.0.0.1" && url.scheme=="http" && url.port==port && url.user==nil && url.password==nil
    }
    static func hash(_ data:Data)->String {SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()}
    static var allowed:Bool {UserDefaults.standard.string(forKey:"cat.node.consent")==bodyHash}
    #if os(iOS)
    static var root:URL {FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("IslandNode",isDirectory:true)}
    #else
    static let root=FileManager.default.temporaryDirectory.appendingPathComponent("IslandCheck-"+UUID().uuidString)
    #endif
    static func revoke(){
        for key in ["cat.node.consent","cat.next","cat.pending","cat.current","cat.previous","cat.trying"] {UserDefaults.standard.removeObject(forKey:key)}
        try? Data().write(to:root.appendingPathComponent("stop"))
    }
    private static let loop:URLSession={
        let config=URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost=12
        config.connectionProxyDictionary=[:]
        config.urlCache=nil
        return URLSession(configuration:config,delegate:NoRedirect(),delegateQueue:nil)
    }()
    static func read(_ r:URLRequest) async throws->Data {
        guard let url=r.url,local(url) else {return try await Tracks.fetch(r)}
        let (bytes,response)=try await loop.data(for:r)
        if let http = response as? HTTPURLResponse, [401, 403].contains(http.statusCode) {
            throw URLError(.userAuthenticationRequired)
        }
        try Net.check(response)
        guard bytes.count<=12_000_000 else {throw Issue("站点数据过大，请切换分类。")}
        return bytes
    }
    static func request(_ url:URL) async throws->URLRequest {
        var r=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:20)
        if local(url) {
            guard allowed else {throw Issue("请在 TVBox 订阅中授权本机猫爪模块。")}
            try await IslandNode.shared.ready()
            r.setValue(token,forHTTPHeaderField:"X-Ruins-Session")
        }
        return r
    }
}

actor IslandNode {
    static let shared=IslandNode()
    private var startup:Task<Void,Error>?
    private var launched=false
    func ready() async throws {
        if let startup {return try await startup.value}
        let job=Task {try await self.launch()}
        startup=job
        do {try await job.value}
        catch {if !launched {startup=nil};throw error}
    }
    private func launch() async throws {
        #if canImport(NodeMobile)
        let fm=FileManager.default
        var root=CatDevice.root
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        var values=URLResourceValues()
        values.isExcludedFromBackup=true
        try root.setResourceValues(values)
        let selected=try await CatUpdates.prepare()
        guard CatDevice.allowed,let script=Bundle.main.path(forResource:"IslandNode",ofType:"cjs") else {throw Issue("本机运行未授权或缺少启动文件。")}
        let state=root.appendingPathComponent("state")
        try? fm.removeItem(at:state)
        try? fm.removeItem(at:root.appendingPathComponent("stop"))
        let args=["node","--no-experimental-fetch",script,root.path,String(CatDevice.port),CatDevice.token]
        launched=true
        let worker=Thread {
            let count=args.reduce(0){$0+$1.utf8.count+1}
            let buffer=UnsafeMutablePointer<CChar>.allocate(capacity:count)
            defer {buffer.deallocate()}
            var argv=[UnsafeMutablePointer<CChar>?]()
            var cursor=buffer
            for arg in args {
                argv.append(cursor)
                let chars=arg.utf8CString
                chars.withUnsafeBufferPointer {cursor.initialize(from:$0.baseAddress!,count:$0.count)}
                cursor=cursor.advanced(by:chars.count)
            }
            argv.append(nil)
            _=argv.withUnsafeMutableBufferPointer {node_start(Int32(args.count),$0.baseAddress!)}
        }
        worker.name="Ruins.Node"
        worker.stackSize=8*1024*1024
        worker.start()
        for _ in 0..<200 {
            if let s=try? String(contentsOf:state,encoding:.utf8),s.hasPrefix(CatDevice.token+" ") {
                if s==CatDevice.token+" ready" {
                    CatUpdates.confirm(selected)
                    Task {await CatUpdates.shared.check()}
                    return
                }
                throw Issue("本机服务启动失败，请退出应用后重试。\n"+String(s.dropFirst(CatDevice.token.count+1).prefix(160)))
            }
            try await Task.sleep(nanoseconds:200_000_000)
        }
        throw Issue("本机服务启动超时。请完全退出应用，重新打开后更新订阅。")
        #else
        throw Issue("当前构建不含 NodeMobile。")
        #endif
    }
}

struct CatRelease {
    let url:URL
    let md5:String
    let size:Int
    static func read(_ data:Data)throws->CatRelease {
        guard data.count<=16384,let obj=try JSONSerialization.jsonObject(with:data) as? [String:Any] else {throw Issue("无法读取版本清单。")}
        let row=(obj["catpaw"] as? [String:Any]) ?? obj
        let md5=BoxHit.str(row["md5"]).lowercased()
        guard let u=URL(string:BoxHit.str(row["url"])),["https","http"].contains(u.scheme ?? ""),
              u.host=="oss4liview.moji.com",u.port==nil,u.user==nil,u.password==nil,u.query==nil,u.fragment==nil,
              u.path.range(of:#"^/thd_file/[0-9]{4}/[0-9]{2}/[0-9]{2}/[a-f0-9]{32}\.jpg$"#,options:.regularExpression) != nil,
              let secure=URL(string:"https://oss4liview.moji.com"+u.path),
              md5.range(of:"^[a-f0-9]{32}$",options:.regularExpression) != nil,
              let size=Int(BoxHit.str(row["size"])),(100000...20000000).contains(size) else {throw Issue("更新来源、大小或校验字段不符合预期。")}
        return CatRelease(url:secure,md5:md5,size:size)
    }
    func verify(_ bytes:Data)throws->String {
        guard bytes.count==size,Insecure.MD5.hash(data:bytes).map({String(format:"%02x",$0)}).joined()==md5,
              let js=String(data:bytes,encoding:.utf8),js.contains("module.exports"),js.contains("start") else {throw Issue("更新包内容或校验不匹配。")}
        return CatDevice.hash(bytes)
    }
}

actor CatUpdates {
    static let shared=CatUpdates()
    #if os(iOS)
    static let prefs=UserDefaults.standard
    #else
    static let prefs=UserDefaults(suiteName:"CatTest-"+UUID().uuidString)!
    #endif
    static var automatic:Bool {prefs.object(forKey:"cat.auto") as? Bool ?? true}
    static var current:String {prefs.string(forKey:"cat.current") ?? CatDevice.bodyHash}
    static var pending:String {prefs.string(forKey:"cat.pending") ?? ""}
    static func message(_ s:String){prefs.set(s,forKey:"cat.report")}
    static func file(_ hash:String)->URL {CatDevice.root.appendingPathComponent(hash+".cjs")}
    static func queue(_ hash:String){
        prefs.set(hash,forKey:"cat.next")
        prefs.removeObject(forKey:"cat.pending")
        message("已安排切换，请完全退出并重开应用。")
    }
    private var checking=false
    func check(manual:Bool=false) async {
        let d=Self.prefs
        guard !checking,CatDevice.allowed,Self.prefs.string(forKey:"cat.next")==nil,Self.prefs.string(forKey:"cat.trying")==nil else {return}
        guard manual || (Self.automatic && Date().timeIntervalSince1970-d.double(forKey:"cat.lastCheck")>86400) else {return}
        checking=true
        defer {checking=false}
        Self.message("检查中…")
        do {
            let path="upload.baicanuc.cn/ossfiles/1768320816/nodejs.txt"
            func load(_ scheme:String) async throws->Data {
                let r=URLRequest(url:URL(string:scheme+"://"+path)!,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:8)
                return try await Tracks.fetch(r)
            }
            let data:Data,authenticated:Bool
            do {data=try await load("https");authenticated=true}
            catch {data=try await load("http");authenticated=false}
            let release=try CatRelease.read(data)
            let installed=Self.current
            if release.md5==d.string(forKey:"cat.md5."+installed) || (installed==CatDevice.bodyHash && release.md5=="8710ed25d632befe7e8ace73d2103fb4"){
                Self.message("当前模块与发布清单一致。")
            } else {
                let (tmp,response)=try await Net.client.download(for:URLRequest(url:release.url,timeoutInterval:60))
                try Net.check(response)
                let bytes=try Data(contentsOf:tmp,options:.mappedIfSafe)
                let hash=try release.verify(bytes)
                guard CatDevice.allowed,manual || Self.automatic else {return}
                try FileManager.default.createDirectory(at:CatDevice.root,withIntermediateDirectories:true)
                try bytes.write(to:Self.file(hash),options:.atomic)
                d.set(release.md5,forKey:"cat.md5."+hash)
                if hash==d.string(forKey:"cat.blocked") && !manual {Self.message("已跳过忽略的版本。")}
                else if hash==installed {Self.message("当前是最新版本。")}
                else if authenticated && Self.automatic && d.string(forKey:"cat.blocked") != hash {
                    Self.queue(hash)
                } else {
                    d.set(hash,forKey:"cat.pending")
                    Self.message(authenticated ? "更新已下载，等待确认。":"清单来自 HTTP。请与可信来源核对 SHA-256 后再启用。")
                }
            }
            d.set(Date().timeIntervalSince1970,forKey:"cat.lastCheck")
        } catch {Self.message("更新检查失败，保留原版本。"+error.localizedDescription)}
    }
    static func prepare() async throws->String {
        let d=prefs
        if let interrupted=d.string(forKey:"cat.trying"), !interrupted.isEmpty {
            d.set(interrupted,forKey:"cat.blocked")
            d.removeObject(forKey:"cat.trying")
            message("新模块上次未启动成功，已退回上一版本。")
        }
        let target=d.string(forKey:"cat.next") ?? current
        d.removeObject(forKey:"cat.next")
        let live=CatDevice.root.appendingPathComponent("service.cjs")
        func cached(_ digest:String)->Data? {
            guard digest.count==64,digest.allSatisfy({$0.isHexDigit}) else {return nil}
            for file in [Self.file(digest),live] {
                if let data=try? Data(contentsOf:file),CatDevice.hash(data)==digest {return data}
            }
            return nil
        }
        let previous=cached(current)
        if let previous, target != current {try previous.write(to:file(current),options:.atomic)}
        var selected=target
        var bytes=cached(target)
        if bytes==nil {selected=current;bytes=previous}
        if bytes==nil {
            let (tmp,response)=try await Net.client.download(for:URLRequest(url:CatDevice.source,timeoutInterval:50))
            try Net.check(response)
            let data=try Data(contentsOf:tmp,options:.mappedIfSafe)
            guard CatDevice.hash(data)==CatDevice.bodyHash else {throw Issue("初始模块校验失败。")}
            bytes=data;selected=CatDevice.bodyHash
        }
        guard let bytes else {throw Issue("未能读取模块。")}
        if selected != current {d.set(selected,forKey:"cat.trying")}
        if (try? Data(contentsOf:live)).map(CatDevice.hash) != selected {try bytes.write(to:live,options:.atomic)}
        return selected
    }
    static func confirm(_ hash:String){
        if current != hash {
            prefs.set(current,forKey:"cat.previous")
            prefs.set(hash,forKey:"cat.current")
            message("已启动新模块，请刷新猫爪订阅。")
        }
        prefs.removeObject(forKey:"cat.trying")
    }
}
