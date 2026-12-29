import Foundation
import Security
import Combine

enum Vault {
    private static func key(_ id:String) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"Ruins.media.v3",kSecAttrAccount as String:id]
    }
    static func put(_ value:String, _ id:String) throws {
        var item=key(id)
        let fields:[String:Any]=[kSecValueData as String:Data(value.utf8),kSecAttrAccessible as String:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        item.merge(fields){_,b in b}
        let status=SecItemAdd(item as CFDictionary,nil)
        if status == errSecDuplicateItem {
            guard SecItemUpdate(key(id) as CFDictionary,fields as CFDictionary)==errSecSuccess else { throw Issue("钥匙串更新失败") }
        } else if status != errSecSuccess { throw Issue("无法使用钥匙串，请检查应用签名。") }
    }
    static func read(_ id:String)->String? {
        var item=key(id)
        item[kSecReturnData as String]=true
        var data:CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary,&data)==errSecSuccess,let bytes=data as? Data else {return nil}
        return String(data:bytes,encoding:.utf8)
    }
    static func erase(_ id:String) { SecItemDelete(key(id) as CFDictionary) }
}

final class NoRedirect:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {completionHandler(nil)}
}

enum Net {
    static let client=URLSession(configuration:.ephemeral,delegate:NoRedirect(),delegateQueue:nil)
    static func check(_ response:URLResponse) throws {
        guard let http=response as? HTTPURLResponse else {throw Issue("服务无响应")}
        switch http.statusCode {
        case 200...299: return
        case 301...399: throw Issue("请直接输入重定向后的最终地址。")
        case 401,403: throw Issue("登录失效或没有读取权限，请检查账户并重新连接。")
        default: throw Issue("服务器返回 HTTP \(http.statusCode)")
        }
    }
    static func data(_ request:URLRequest) async throws ->Data {
        let (data,response)=try await client.data(for:request)
        try check(response)
        guard data.count<32_000_000 else {throw Issue("响应太大，请选择较小的媒体目录。")}
        return data
    }
    static func endpoint(_ base:URL,_ path:String,_ params:[String:String]=[:]) throws -> URL {
        guard var c=URLComponents(url:base.appendingPathComponent(path),resolvingAgainstBaseURL:false) else { throw Issue("地址无效") }
        if !params.isEmpty { c.queryItems=params.map { URLQueryItem(name:$0.key,value:$0.value) } }
        guard let u=c.url else { throw Issue("无法构造地址") }
        return u
    }
}

enum Provider:String,Codable,CaseIterable { case smb="SMB", dav="WebDAV", emby="Emby", jelly="Jellyfin" }
struct Server:Identifiable,Codable {
    var id=UUID()
    var name:String
    var kind:Provider
    var base:URL
    var uid:String?
    var key:String { "server:"+id.uuidString }
    var clientInfo:String { "MediaBrowser Client=\"Ruins\", Device=\"iOS\", DeviceId=\"\(id.uuidString)\", Version=\"1.2.0\"" }
    func trusted(_ u:URL)->Bool {
        guard kind != .smb,u.scheme==base.scheme,Catalog.web(u.absoluteString) != nil,u.user==nil,u.password==nil,u.host?.lowercased()==base.host?.lowercased(),(u.port ?? 443)==(base.port ?? 443) else {return false}
        let root=base.standardized.path
        let p=u.standardized.path
        return !p.split(separator:"/").contains("..") && (root=="/" || root.isEmpty || p==root || p.hasPrefix(root.hasSuffix("/") ? root : root+"/"))
    }
    func request(_ u:URL,secret:String?=nil) throws -> URLRequest {
        guard trusted(u),let token=secret ?? Vault.read(key) else { throw Issue("服务器地址或登录状态无效") }
        var r=URLRequest(url:u,timeoutInterval:45)
        if kind == .dav {
            if !token.isEmpty {r.setValue("Basic "+token,forHTTPHeaderField:"Authorization")}
        } else {
            let header=clientInfo+", Token=\"\(token)\""
            r.setValue(header,forHTTPHeaderField:"Authorization")
            if kind == .emby {r.setValue(token,forHTTPHeaderField:"X-Emby-Token")}
        }
        return r
    }
    struct Login:Decodable { struct UserInfo:Decodable {let Id:String}; let User:UserInfo;let AccessToken:String }
    mutating func login(_ user:String,_ password:String) async throws ->String {
        if kind == .smb {return String(decoding:try JSONEncoder().encode(ShareLogin(user:user,password:password)),as:UTF8.self)}
        if kind == .dav { return user.isEmpty ? "" : Data("\(user):\(password)".utf8).base64EncodedString() }
        var r=URLRequest(url:try Net.endpoint(base,"Users/AuthenticateByName"))
        r.httpMethod="POST"
        r.setValue("application/json",forHTTPHeaderField:"Content-Type")
        r.setValue(clientInfo,forHTTPHeaderField:"Authorization")
        if kind == .emby {r.setValue(clientInfo,forHTTPHeaderField:"X-Emby-Authorization")}
        r.httpBody=try JSONEncoder().encode(["Username":user,"Pw":password])
        let response=try JSONDecoder().decode(Login.self,from:try await Net.data(r))
        uid=response.User.Id
        return response.AccessToken
    }
    struct Page:Decodable {let Items:[Item];let TotalRecordCount:Int?}
    struct Item:Decodable {
        let Id:String
        let Name:String
        let SeriesName:String?
        let SeriesId:String?
        let IndexNumber:Int?
        let ParentIndexNumber:Int?
        let Overview:String?
        let ProductionYear:Int?
        let Container:String?
        let RunTimeTicks:Double?
        let ImageTags:[String:String]?
    }
    func film(_ item:Item) throws ->Film {
        let u=try Net.endpoint(base,"Videos/\(item.Id)/stream",["Static":"true"])
        let art=item.SeriesId ?? item.Id
        let poster=try Net.endpoint(base,"Items/\(art)/Images/Primary",["maxWidth":"1000","quality":"92"])
        var f=Film(title:item.Name,group:item.SeriesName ?? name,address:key+"/"+item.Id,poster:poster,source:key,summary:item.Overview)
        f.remote=u; f.ext=item.Container?.components(separatedBy:",").first
        f.series=item.SeriesName; f.season=item.ParentIndexNumber; f.episode=item.IndexNumber
        f.seriesID=item.SeriesId; f.year=item.ProductionYear
        f.duration=max(0,(item.RunTimeTicks ?? 0)/10_000_000)
        return f
    }
    func scan(_ secret:String?=nil) async throws ->[Film] {
        #if canImport(AMSMB2)
        if kind == .smb {return try await Share(self,secret).scan()}
        #endif
        if kind == .dav { return try await davScan(secret) }
        guard let uid else {throw Issue("缺少用户编号")}
        var result:[Film]=[]
        while true {
            try Task.checkCancellation()
            let path=kind == .jelly ? "Items" : "Users/\(uid)/Items"
            let u=try Net.endpoint(base,path,["UserId":uid,"Recursive":"true","IncludeItemTypes":"Movie,Episode","Fields":"Overview,ProductionYear,Container,SeriesName","StartIndex":String(result.count),"Limit":"200","SortBy":"SortName","SortOrder":"Ascending"])
            let page=try JSONDecoder().decode(Page.self,from:try await Net.data(request(u,secret:secret)))
            result += try page.Items.map(film)
            if page.Items.isEmpty || result.count >= (page.TotalRecordCount ?? Int.max) || (page.TotalRecordCount == nil && page.Items.count<200) { break }
            if result.count>=20000 {throw Issue("媒体库超过 2 万条，请使用较小的用户媒体库。")}
        }
        return result
    }
    func davScan(_ secret:String?) async throws ->[Film] {
        var folders=[base], visited=Set<String>(), result=[Film]()
        while let folder=folders.popLast() {
            try Task.checkCancellation()
            guard visited.insert(folder.standardized.path).inserted else {continue}
            if visited.count>300 {throw Issue("子目录超过 300 个，请指定更具体的 WebDAV 路径。")}
            var r=try request(folder,secret:secret)
            r.httpMethod="PROPFIND";r.setValue("1",forHTTPHeaderField:"Depth")
            r.setValue("application/xml",forHTTPHeaderField:"Content-Type")
            r.httpBody=Data(#"<d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/></d:prop></d:propfind>"#.utf8)
            let entries=try DAV.parse(try await Net.data(r))
            let tracks=entries.compactMap { pair -> URL? in
                guard !pair.1,let track=URL(string:pair.0,relativeTo:folder)?.absoluteURL,trusted(track),["srt","vtt"].contains(track.pathExtension.lowercased()) else {return nil};return track
            }
            for (href,isDir) in entries {
                guard let u=URL(string:href,relativeTo:folder)?.absoluteURL,trusted(u),u.query==nil,u.fragment==nil,u.standardized.path != folder.standardized.path else {continue}
                if isDir {folders.append(u.hasDirectoryPath ? u : u.appendingPathComponent("",isDirectory:true));continue}
                guard Film.formats.contains(u.pathExtension.lowercased()) else {continue}
                var f=Film(title:u.deletingPathExtension().lastPathComponent,group:folder.lastPathComponent.isEmpty ? name : folder.lastPathComponent,address:key+u.path,source:key)
                f.remote=u; f.sidecar=LAN.select(u,tracks); f.detectEpisode()
                result.append(f)
            }
        }
        return result
    }
}

final class DAV:NSObject,XMLParserDelegate {
    var entries:[(String,Bool)]=[]
    var dir=false,reading=false,href=""
    static func parse(_ data:Data) throws ->[(String,Bool)] {
        let d=DAV(),parser=XMLParser(data:data)
        parser.shouldProcessNamespaces=true
        parser.shouldResolveExternalEntities=false
        parser.delegate=d
        guard parser.parse() else {throw Issue("WebDAV 响应无效，请确认目录地址。")}
        return d.entries
    }
    func parser(_ parser:XMLParser,didStartElement name:String,namespaceURI:String?,qualifiedName:String?,attributes:[String:String]) {
        if name=="response" {dir=false;href=""}
        if name=="href" {reading=true}
        if name=="collection" {dir=true}
    }
    func parser(_ parser:XMLParser,foundCharacters string:String) {if reading {href+=string}}
    func parser(_ parser:XMLParser,didEndElement name:String,namespaceURI:String?,qualifiedName:String?) {
        if name=="href" {reading=false}
        if name=="response" {entries.append((href.trimmingCharacters(in:.whitespacesAndNewlines),dir))}
    }
}

extension Film {
    static let formats=Set("mp4 mov mkv webm m4v avi ts wmv flv mpg mpeg m2ts ogv 3gp asf rmvb vob".split(separator:" ").map(String.init))
    var format:String { (ext ?? url?.pathExtension ?? "").lowercased() }
    var useMPV:Bool { Self.formats.contains(format) && !["mov","mp4","m4v"].contains(format) }
    func matchesEpisode(_ raw: String) -> Bool {
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty { return true }
        if let episode, let number = Int(query) { return episode == number }
        return (label + " " + title).localizedCaseInsensitiveContains(query)
    }
    var label:String {
        guard let episode else {return title}
        return String(format:"S%02d E%02d",season ?? 1,episode)
    }
    mutating func detectEpisode() {
        guard series==nil else {return}
        for pattern in [#"(?i)^(.+?)[ ._-]*S(\d{1,3})[ ._-]*E(\d{1,4})"#,#"^(.+?)[ ._-]*第(?:(\d+)季)?(\d+)[集话]"#] {
            guard let re=try? NSRegularExpression(pattern:pattern),let m=re.firstMatch(in:title,range:NSRange(title.startIndex...,in:title)) else {continue}
            func part(_ n:Int,_ value:String)->String? {Range(m.range(at:n),in:value).map{String(value[$0])}}
            series=part(1,title)?.replacingOccurrences(of:".",with:" ")
            season=Int(part(2,title) ?? "1");episode=Int(part(3,title) ?? "")
            return
        }
    }
}

extension Library {
    func queue(for film:Film)->[Film] {
        let list=films.filter { other in
            guard other.source==film.source else {return false}
            if let id=film.seriesID {return other.seriesID==id}
            if let series=film.series {return other.series==series}
            return other.group==film.group && other.series==nil
        }
        if film.series==nil {return list}
        return list.sorted { ($0.season ?? 1,$0.episode ?? 0,$0.title)<($1.season ?? 1,$1.episode ?? 0,$1.title) }
    }
    func server(_ f:Film)->Server? {servers.first{$0.key==f.source}}
    func install(_ server:Server,token:String,rows:[Film]) throws {
        guard !rows.isEmpty else {throw Issue("没有找到影片或剧集，请检查目录与读取权限。")}
        try Vault.put(token,server.key)
        do {try connect(server, rows: rows)}
        catch {Vault.erase(server.key);throw error}
    }
}
