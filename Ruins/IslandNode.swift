import Foundation
import CryptoKit
#if canImport(NodeMobile)
import NodeMobile
#endif

enum CatDevice {
    static let shellHash="ee8c6225a879de2066257aa2479853cb6496094bc37457d3f8c31961534028b5"
    static let bodyHash="e968227c48144340c1191ae929d6009f1d9f67d46f11db32c407fa63c7bbfdd4"
    static let source=URL(string:"https://oss4liview.moji.com/thd_file/2026/12/24/a4b4c053612689e189c086934e7d0ca9.jpg")!
    // Retain the old endpoint only for the first pre-isolation subscription.
    static let port: Int = {
        let old = UserDefaults.standard.integer(forKey: "cat.node.port")
        if (49152...64000).contains(old) { return old }
        let n = Int.random(in: 49152...64000)
        UserDefaults.standard.set(n, forKey: "cat.node.port")
        return n
    }()
    static var config: URL { profile(port).config }
    private static let lock = NSLock()
    private static var instances: [Int: CatProfile] = [:]
    static func profile(_ number: Int) -> CatProfile {
        lock.lock()
        defer { lock.unlock() }
        if let instance = instances[number] { return instance }
        let instance = CatProfile(number)
        instances[number] = instance
        return instance
    }
    static func allocate() throws -> CatProfile {
        lock.lock()
        defer { lock.unlock() }
        let d = UserDefaults.standard
        var ports = d.array(forKey: "cat.assigned") as? [Int] ?? []
        let used = Set(ports + [port])
        guard let n = (49152...64000).filter({ !used.contains($0) }).randomElement() else {
            throw Issue("无法分配新的本机端口。")
        }
        ports.append(n)
        d.set(ports, forKey: "cat.assigned")
        let instance = CatProfile(n)
        instances[n] = instance
        return instance
    }
    static func local(_ url: URL) -> Bool {
        guard url.host == "127.0.0.1", url.scheme == "http", url.user == nil, url.password == nil,
              let n = url.port else { return false }
        return n == port || (UserDefaults.standard.array(forKey: "cat.assigned") as? [Int])?.contains(n) == true
    }
    static func authorized(_ url: URL) -> Bool {
        guard local(url), let n = url.port else { return false }
        return profile(n).allowed
    }
    static func hash(_ data:Data)->String {SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()}
    #if os(iOS)
    static var root:URL {FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("IslandNode",isDirectory:true)}
    #else
    static let root=FileManager.default.temporaryDirectory.appendingPathComponent("IslandCheck-"+UUID().uuidString)
    #endif
    static func read(_ r:URLRequest) async throws->Data {
        guard let url=r.url,local(url) else {return try await Tracks.fetch(r)}
        guard let n = url.port, authorized(url) else { throw Issue("该源未授权。") }
        let (bytes,response)=try await profile(n).session.data(for:r)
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
            guard let n = url.port, authorized(url) else {throw Issue("请在 TVBox 订阅中授权本机猫爪模块。")}
            let instance = profile(n)
            try await IslandNode.shared.ready(instance)
            try Task.checkCancellation()
            guard instance.allowed else { throw Issue("该源已停用。") }
            r.setValue(instance.token,forHTTPHeaderField:"X-Ruins-Session")
        }
        return r
    }
}

final class CatProfile: @unchecked Sendable {
    let port: Int
    let root: URL
    let prefs: UserDefaults
    let token = UUID().uuidString
    let updates: CatUpdates
    var config: URL { URL(string: "http://127.0.0.1:\(port)/config")! }
    var allowed: Bool { prefs.string(forKey: "cat.node.consent") == CatDevice.bodyHash }
    let session: URLSession
    init(_ number: Int) {
        port = number
        let legacy = number == CatDevice.port
        root = legacy ? CatDevice.root : CatDevice.root.deletingLastPathComponent()
            .appendingPathComponent("RuinsSource-\(number)", isDirectory: true)
        #if os(iOS)
        prefs = legacy ? .standard : UserDefaults(suiteName: "ruins.source.\(number)")!
        #else
        prefs = UserDefaults(suiteName: "RuinsTest-" + UUID().uuidString)!
        #endif
        updates = CatUpdates(root: root, prefs: prefs)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:]
        cfg.httpShouldSetCookies = false
        cfg.httpMaximumConnectionsPerHost = 12
        cfg.urlCache = nil
        session = URLSession(configuration: cfg, delegate: NoRedirect(), delegateQueue: nil)
    }
    func authorize() { prefs.set(CatDevice.bodyHash, forKey: "cat.node.consent") }
    func revoke() {
        prefs.removeObject(forKey: "cat.node.consent")
        Task { await IslandNode.shared.stop(self) }
    }
}

actor IslandNode {
    static let shared = IslandNode()
    private let inbox = FileManager.default.temporaryDirectory.appendingPathComponent("Ruins-" + UUID().uuidString)
    private var launched = false
    private var jobs = [Int: Task<Void, Error>]()
    private func command(_ profile: CatProfile, stop: Bool) throws {
        let body: [String: Any] = ["directory":profile.root.path, "port":profile.port,
                                   "nonce":profile.token, "stop":stop]
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: body).write(
            to: inbox.appendingPathComponent("\(profile.port).json"), options: .atomic)
    }
    func stop(_ profile: CatProfile) {
        guard !profile.allowed else { return }
        jobs[profile.port]?.cancel()
        if launched { try? command(profile, stop: true) }
    }
    func ready(_ profile: CatProfile) async throws {
        if let job = jobs[profile.port] { return try await job.value }
        let job = Task { try await self.launch(profile) }
        jobs[profile.port] = job
        defer { jobs[profile.port] = nil }
        try await job.value
    }
    private func startHost() throws {
        if launched { return }
        #if canImport(NodeMobile)
        guard let script = Bundle.main.path(forResource: "IslandNode", ofType: "cjs") else {
            throw Issue("缺少本机服务组件。")
        }
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let args = ["node","--no-experimental-fetch",script,"--profiles",inbox.path]
        launched = true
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
        #else
        throw Issue("当前构建不含 NodeMobile。")
        #endif
    }
    private func launch(_ profile: CatProfile) async throws {
        var root = profile.root
        let state = root.appendingPathComponent("state")
        let prefix = profile.token + " "
        if launched, (try? String(contentsOf: state, encoding: .utf8)) == prefix + "ready" { return }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
        let selected = try await profile.updates.prepare()
        try Task.checkCancellation()
        guard profile.allowed else { throw Issue("该源未授权。") }
        try startHost()
        try? FileManager.default.removeItem(at: state)
        try? FileManager.default.removeItem(at: root.appendingPathComponent("stop"))
        try command(profile, stop: false)
        for _ in 0..<200 {
            try Task.checkCancellation()
            if let value = try? String(contentsOf: state, encoding: .utf8), value.hasPrefix(prefix) {
                if value == prefix + "ready" {
                    await profile.updates.confirm(selected)
                    Task { await profile.updates.check() }
                    return
                }
                throw Issue("本机源启动失败：" + String(value.dropFirst(prefix.count).prefix(160)))
            }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        try? command(profile, stop: true)
        throw Issue("该源启动超时，请重试。")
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
    let root: URL
    let prefs: UserDefaults
    init(root: URL, prefs: UserDefaults) { self.root = root; self.prefs = prefs }
    var automatic:Bool {prefs.object(forKey:"cat.auto") as? Bool ?? true}
    var current:String {prefs.string(forKey:"cat.current") ?? CatDevice.bodyHash}
    var pending:String {prefs.string(forKey:"cat.pending") ?? ""}
    func message(_ s:String){prefs.set(s,forKey:"cat.report")}
    func file(_ hash:String)->URL {root.appendingPathComponent(hash+".cjs")}
    func queue(_ hash:String){
        prefs.set(hash,forKey:"cat.next")
        prefs.removeObject(forKey:"cat.pending")
        message("已安排切换，请完全退出并重开应用。")
    }
    private var checking=false
    func check(manual:Bool=false) async {
        let d=self.prefs
        guard !checking,(prefs.string(forKey:"cat.node.consent") == CatDevice.bodyHash),self.prefs.string(forKey:"cat.next")==nil,self.prefs.string(forKey:"cat.trying")==nil else {return}
        guard manual || (self.automatic && Date().timeIntervalSince1970-d.double(forKey:"cat.lastCheck")>86400) else {return}
        checking=true
        defer {checking=false}
        self.message("检查中…")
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
            let installed=self.current
            if release.md5==d.string(forKey:"cat.md5."+installed) || (installed==CatDevice.bodyHash && release.md5=="8710ed25d632befe7e8ace73d2103fb4"){
                self.message("当前模块与发布清单一致。")
            } else {
                let (tmp,response)=try await Net.client.download(for:URLRequest(url:release.url,timeoutInterval:60))
                try Net.check(response)
                let bytes=try Data(contentsOf:tmp,options:.mappedIfSafe)
                let hash=try release.verify(bytes)
                guard (prefs.string(forKey:"cat.node.consent") == CatDevice.bodyHash),manual || self.automatic else {return}
                try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
                try bytes.write(to:self.file(hash),options:.atomic)
                d.set(release.md5,forKey:"cat.md5."+hash)
                if hash==d.string(forKey:"cat.blocked") && !manual {self.message("已跳过忽略的版本。")}
                else if hash==installed {self.message("当前是最新版本。")}
                else if authenticated && self.automatic && d.string(forKey:"cat.blocked") != hash {
                    self.queue(hash)
                } else {
                    d.set(hash,forKey:"cat.pending")
                    self.message(authenticated ? "更新已下载，等待确认。":"清单来自 HTTP。请与可信来源核对 SHA-256 后再启用。")
                }
            }
            d.set(Date().timeIntervalSince1970,forKey:"cat.lastCheck")
        } catch {self.message("更新检查失败，保留原版本。"+error.localizedDescription)}
    }
    func prepare() async throws->String {
        let d=prefs
        if let interrupted=d.string(forKey:"cat.trying"), !interrupted.isEmpty {
            d.set(interrupted,forKey:"cat.blocked")
            d.removeObject(forKey:"cat.trying")
            message("新模块上次未启动成功，已退回上一版本。")
        }
        let target=d.string(forKey:"cat.next") ?? current
        d.removeObject(forKey:"cat.next")
        let live=root.appendingPathComponent("service.cjs")
        func cached(_ digest:String)->Data? {
            guard digest.count==64,digest.allSatisfy({$0.isHexDigit}) else {return nil}
            for file in [self.file(digest),live] {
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
    func confirm(_ hash:String){
        if current != hash {
            prefs.set(current,forKey:"cat.previous")
            prefs.set(hash,forKey:"cat.current")
            message("已启动新模块，请刷新猫爪订阅。")
        }
        prefs.removeObject(forKey:"cat.trying")
    }
}
