import Foundation
import Combine
import CryptoKit

struct BoxSite:Identifiable,Codable,Hashable {
    var name:String
    var api:URL
    let type:Int
    var ext:String?
    var enabled=true
    var plugin:String?
    var jar:URL?
    var digest:String?
    var owner: UUID?
    var searchable: Bool?
    var supportsSearch: Bool { !utility && searchable != false }
    var utility:Bool {
        plugin=="cat" && ["push","baseset","mypan","gengxin"].contains(api.deletingLastPathComponent().lastPathComponent)
    }
    var endpointID:String {api.absoluteString+"|"+(ext ?? "")+(plugin.map{"|"+$0} ?? "")+(jar.map{"|"+$0.absoluteString} ?? "")}
    var id: String { (owner.map { $0.uuidString + "|" } ?? "") + endpointID }
    func endpoint(_ params:[String:String]) throws->URL {
        guard var c=URLComponents(url:api,resolvingAgainstBaseURL:false) else {throw Issue("无效站点地址")}
        var q=params
        if type==4,let ext,!ext.isEmpty {q["extend"]=ext}
        let old=(c.queryItems ?? []).filter{q[$0.name]==nil}
        c.queryItems=old+q.keys.sorted().map{URLQueryItem(name:$0,value:q[$0])}
        c.percentEncodedQuery=c.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        guard let url=c.url else {throw Issue("无法构造站点查询")}
        return url
    }
    func fetch(_ params:[String:String]) async throws->[BoxHit] {
        let data:Data
        if plugin != nil && plugin != "cms" {
            let id=params["ids"] ?? "",wd=params["wd"] ?? ""
            data=try await rpc(!id.isEmpty ? "detail":wd.isEmpty ? "home":"search",wd:wd,pg:params["pg"] ?? "1",id:id)
        } else {data=try await BoxFeed.get(endpoint(params))}
        return try BoxHit.decode(data,site:self,fallbackID:params["ids"])
    }
    var priority:Int {
        if utility {return 5}
        if plugin != "cat" {return 1}
        if name.contains("秒播") || name.contains("动漫") || name.contains("短剧") {return 0}
        if name.contains("直播") || name.contains("影视") {return 1}
        return name.contains("4K") ? 3:2
    }
    struct Facet: Identifiable {
        struct Choice: Identifiable {
            let id:String
            let name:String
        }
        let id:String
        let name:String
        let options:[Choice]

        static func parse(_ input:Any?) -> [Facet] {
            let rows = input as? [Any] ?? []
            var keys = Set<String>()
            return rows.prefix(20).compactMap { raw in
                guard let row = raw as? [String:Any] else { return nil }
                let key = BoxHit.str(row["key"] ?? row["id"])
                let label = BoxHit.str(row["name"] ?? row["title"])
                guard !key.isEmpty, key.count <= 64, !keys.contains(key),
                      let values = (row["value"] ?? row["values"] ?? row["options"]) as? [Any] else { return nil }
                var seen = Set<String>()
                var options = [Choice]()
                for entry in values.prefix(200) {
                    let item = entry as? [String:Any]
                    let value = BoxHit.str(item?["v"] ?? item?["value"] ?? item?["id"] ?? entry)
                    let title = BoxHit.str(item?["n"] ?? item?["name"] ?? item?["label"] ?? entry)
                    guard !value.isEmpty, value.count <= 256, !["全部","不限"].contains(title),
                          seen.insert(value).inserted else { continue }
                    options.append(Choice(id:value,name:title.isEmpty ? value : title))
                }
                guard !options.isEmpty else { return nil }
                keys.insert(key)
                return Facet(id:key,name:label.isEmpty ? key : label,options:options)
            }
        }
    }
    struct Category: Identifiable {
        let id: String
        let name: String
        var facets: [Facet] = []
    }
    func categories() async throws -> [Category] {
        guard !utility, engine != "JAR" else { return [] }
        let data: Data
        if plugin == nil || plugin == "cms" {
            data = try await BoxFeed.get(endpoint(type == 4 ? [:] : ["ac":"list"]))
        } else { data = try await rpc("classes") }
        if String(decoding:data.prefix(80),as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:"\u{feff}"))).hasPrefix("<") {
            let delegate = BoxXML()
            let parser = XMLParser(data:data)
            parser.shouldResolveExternalEntities = false
            parser.delegate = delegate
            guard parser.parse() else { throw Issue("XML 分类格式无效。") }
            return delegate.categories
        }
        let object = try JSONSerialization.jsonObject(with:data,options:[.json5Allowed])
        let root = object as? [String:Any]
        let nested = root?["data"] as? [String:Any]
        let rawFilters = root?["filters"] ?? nested?["filters"]
        var filters = rawFilters as? [String:Any]
        if let text = rawFilters as? String, text.utf8.count <= 512_000 {
            filters = try? JSONSerialization.jsonObject(with:Data(text.utf8)) as? [String:Any]
        }
        let value: Any = root?["class"] ?? nested?["class"] ?? root?["categories"] ?? object
        guard let rows = value as? [[String:Any]] else { return [] }
        var seen = Set<String>()
        return rows.prefix(100).compactMap { row in
            let id = BoxHit.str(row["type_id"] ?? row["id"])
            let title = BoxHit.str(row["type_name"] ?? row["name"])
            guard !id.isEmpty, !title.isEmpty, seen.insert(id).inserted else { return nil }
            let criteria = row["filters"] ?? filters?[id]
            let parsed = Facet.parse(criteria)
            let allowed = ["area","year","lang","class","by","letter","sort"]
            let available = (plugin == nil && type != 4) || plugin == "cms" ? parsed.filter { allowed.contains($0.id) } : parsed
            return Category(id:id,name:title,facets:available)
        }
    }
    func category(_ id:String, page:Int, filters:[String:String] = [:]) async throws -> [BoxHit] {
        if plugin == nil || plugin == "cms" {
            let xml = type == 0 || (plugin == "cms" && api.path.lowercased().contains("xml"))
            var params = ["ac":xml ? "videolist":"detail","t":id,"pg":String(page)]
            if type == 4 && !filters.isEmpty {
                params["ext"] = try JSONSerialization.data(withJSONObject:filters,options:[.sortedKeys]).base64EncodedString()
            } else {
                for key in ["area","year","lang","class","by","letter","sort"] {
                    if let selected = filters[key] { params[key] = selected }
                }
            }
            return try await fetch(params)
        }
        let data = try await rpc("category",pg:String(page),id:id,filters:filters)
        return try BoxHit.decode(data,site:self)
    }
    func browse() async throws->[BoxHit] {
        do {
            let rows=try await search("",page:1)
            if !rows.isEmpty {return rows}
        } catch {
            try Task.checkCancellation()
            if plugin != "cat" || utility {
                if let channels = try? await categories(), let first = channels.first {
                    return try await category(first.id,page:1)
                }
                throw error
            }
        }
        try Task.checkCancellation()
        guard plugin=="cat",!utility else {
            if let channels = try? await categories(), let first = channels.first {
                return try await category(first.id,page:1)
            }
            return []
        }
        guard supportsSearch else { return [] }
        let keyword=name.contains("动漫") ? "海贼王":name.contains("短剧") ? "总裁":"中国"
        let fallback = try await search(keyword,page:1)
        if fallback.isEmpty { await expireSession() }
        return fallback
    }
    func search(_ term:String,page:Int) async throws->[BoxHit] {
        if !term.isEmpty && !supportsSearch { throw Issue("该站点不支持搜索。") }
        var p=["pg":String(page)]
        if type != 4 {p["ac"]="list"}
        if !term.isEmpty {p["wd"]=term}
        if type==4 && !term.isEmpty {p["quick"]="false"}
        return try await fetch(p)
    }
    func details(_ hit:BoxHit) async throws->BoxHit {
        if !hit.lines.isEmpty {return hit}
        if hit.key.isEmpty {throw Issue("该条目没有详情编号。")}
        let xml = type == 0 || (plugin == "cms" && api.path.lowercased().contains("xml"))
        var rows: [BoxHit]
        do {
            rows = try await fetch(["ac":xml ? "videolist":"detail","ids":hit.key])
        } catch {
            guard type == 4 && plugin == nil && !(error is URLError) else { throw error }
            rows = []
        }
        if type == 4 && plugin == nil && !rows.contains(where: { !$0.lines.isEmpty }) {
            try Task.checkCancellation()
            rows=try await fetch(["ids":hit.key])
        }
        guard let row=rows.first(where:{$0.key==hit.key}) ?? (rows.count==1 ? rows.first:nil),!row.lines.isEmpty else {
            throw Issue("该条目未返回剧集，可能是目录或需要登录的资源。请改选其他条目。")
        }
        if row.title == "影片详情" {
            return BoxHit(site:self,key:hit.key,title:hit.title,poster:row.poster ?? hit.poster,
                          note:row.note.isEmpty ? hit.note : row.note,year:row.year.isEmpty ? hit.year : row.year,
                          info:row.info.isEmpty ? hit.info : row.info,lines:row.lines,score:row.score)
        }
        return row
    }
}
struct BoxFeed:Identifiable,Codable {
    var id=UUID()
    var name:String
    var url:URL
    var sites:[BoxSite]
    var skipped:Int
    var date=Date()
    var inactive: Bool { profile?.allowed == false || !sites.contains(where: \.enabled) }

    func mergingRefresh(_ incoming: BoxFeed) throws -> BoxFeed {
        guard incoming.url == url, !incoming.sites.isEmpty,
              incoming.profile?.port == profile?.port else {
            throw Issue("订阅地址或运行方式已改变，请核对来源后重新添加。")
        }
        var result = incoming
        result.id = id
        let scoped = sites.first?.owner != nil
        let switches = Dictionary(sites.map { ($0.endpointID, $0.enabled) }, uniquingKeysWith: { a,_ in a })
        let enabled = sites.contains(where: \.enabled)
        for i in result.sites.indices {
            result.sites[i].owner = scoped ? id : nil
            result.sites[i].enabled = switches[result.sites[i].endpointID] ?? enabled
        }
        return result
    }
    static func get(_ url:URL) async throws->Data {
        var r=URLRequest(url:url,timeoutInterval:14)
        r.setValue("Ruins/1.2.0 (iOS)",forHTTPHeaderField:"User-Agent")
        return try await Tracks.fetch(r,redirect:true)
    }
    static func configuration(_ data:Data) throws -> [String:Any] {
        guard data.count <= 12_000_000 else { throw Issue("订阅配置过大。") }
        var bytes = data
        for depth in 0...2 {
            let value = try? JSONSerialization.jsonObject(with:bytes,options:[.json5Allowed,.fragmentsAllowed])
            if let root = value as? [String:Any] {
                if root["sites"] == nil, root["urls"] == nil, root["video"] == nil,
                   let nested = root["data"] as? [String:Any] { return nested }
                return root
            }
            if let list = value as? [Any], !list.isEmpty {
                let rows = list.compactMap { $0 as? [String:Any] }
                if rows.contains(where: { $0["api"] != nil }) { return ["sites":list] }
                if rows.contains(where: { $0["url"] != nil }) || list.allSatisfy({ $0 is String }) { return ["urls":list] }
            }
            guard depth < 2 else { break }
            if let string = value as? String { bytes = Data(string.utf8); continue }
            var text = String(decoding:bytes,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:"\u{feff}")))
            for prefix in ["data:application/json;base64,","base64://","base64,"] where text.hasPrefix(prefix) {
                text.removeFirst(prefix.count)
                break
            }
            text.removeAll { $0.isWhitespace }
            text = text.replacingOccurrences(of:"-",with:"+").replacingOccurrences(of:"_",with:"/")
            text += String(repeating:"=",count:(4 - text.utf8.count % 4) % 4)
            guard !text.isEmpty, let decoded = Data(base64Encoded:text) else { break }
            bytes = decoded
        }
        throw Issue("无法读取订阅，请检查 JSON 或 Base64 配置。")
    }

    static func parse(_ data:Data,base:URL,name:String) throws->BoxFeed {
        try parseRoot(configuration(data),base:base,name:name)
    }
    static func parseRoot(_ root:[String:Any],base:URL,name:String) throws->BoxFeed {
        guard let entries = (root["sites"] ?? (root["video"] as? [String:Any])?["sites"]) as? [Any] else {throw Issue("需要带 sites 数组的 TVBox 配置。")}
        let rows = entries.compactMap { $0 as? [String:Any] }
        var seen=Set<String>(),list=[BoxSite]()
        for row in rows {
            let type=Int(BoxHit.str(row["type"])) ?? 1
            let raw=BoxHit.str(row["api"])
            guard !raw.isEmpty,list.count<200 else {continue}
            let label=BoxHit.str(row["name"])
            var ext=row["ext"] as? String
            if let obj=row["ext"],JSONSerialization.isValidJSONObject(obj),let bytes=try? JSONSerialization.data(withJSONObject:obj,options:[.sortedKeys]) {ext=String(decoding:bytes,as:UTF8.self)}
            let plugin:String?,api:URL
            var archive:URL?
            if (root["video"] != nil || base.lastPathComponent == "config") && raw.contains("/spider/") {
                guard let u=BoxHit.link(raw,base:base),u.host==base.host,u.scheme==base.scheme,u.port==base.port else {continue}
                api=u;plugin="cat"
            } else if type==3 || type==10 {
                if ["csp_json","csp_xml","csp_appysv2"].contains(raw.lowercased()),let path=ext,let u=BoxHit.link(path,base:base),path.contains("/") {
                    api=u;plugin="cms";ext=nil
                } else if raw.hasPrefix("csp_") {
                    plugin=raw;api=base
                    let path=BoxHit.str(row["jar"] ?? root["spider"]).components(separatedBy:";").first ?? ""
                    if let u=BoxHit.link(path,base:base),u.pathExtension.lowercased()=="jar" {archive=u}
                    if archive==nil {ext=nil}
                }
                else {
                    guard let js=BoxHit.link(raw,base:base),js.pathExtension.lowercased()=="js" || type==10 else {continue}
                    if let path=ext,let rule=BoxHit.link(path,base:base),rule.pathExtension.lowercased()=="js",js.lastPathComponent.lowercased().contains("dr") {
                        api=rule;plugin="drpy";ext=nil
                    } else {
                        api=js;plugin="js"
                        if let path=ext,path.hasPrefix("."),let resolved=BoxHit.link(path,base:base) {ext=resolved.absoluteString}
                    }
                }
            } else {
                guard [0,1,4].contains(type),let url=BoxHit.link(raw,base:base),raw.contains("/") else {continue}
                api=url;plugin=nil
            }
            let canSearch = !["0","false","no"].contains(BoxHit.str(row["searchable"]).lowercased())
            let site=BoxSite(name:label.isEmpty ? (api.host ?? "站点"):label,api:api,type:type,ext:ext,enabled:plugin==nil && canSearch,plugin:plugin,jar:archive,searchable:canSearch)
            if seen.insert(site.id).inserted {list.append(site)}
        }
        guard !list.isEmpty else {throw Issue("未发现兼容的 TVBox 站点。请检查 sites、type 和 api。")}
        return BoxFeed(name:name.isEmpty ? (base.host ?? "TVBox"):name,url:base,sites:list,skipped:entries.count-list.count)
    }
}
struct PlayLink:Codable,Identifiable {
    var name:String
    var url:URL
    var action:MediaAction?
    var id:String {url.absoluteString}
}
struct EpisodeNumber: Hashable {
    let season: Int
    let episode: Int
    private static let pattern = try! NSRegularExpression(
        pattern: #"(?i)^\s*(?:(?:S|第)\s*([0-9]{1,3})(?=\s*(?:季|[-._ ]*E))\s*季?\s*[-._ ]*)?(?:EP?|第)?\s*([0-9]{1,5})\s*(?:集|话|期)?\s*$"#)
    static func parse(_ text:String) -> EpisodeNumber? {
        guard let match = pattern.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)),
              let group = Range(match.range(at:2),in:text), let n = Int(text[group]) else { return nil }
        let season = Range(match.range(at:1),in:text).flatMap { Int(text[$0]) } ?? 1
        return EpisodeNumber(season:season,episode:n)
    }
}

struct BoxEpisode:Identifiable {
    let name:String
    let url:URL
    var action:MediaAction?
    var id:String {url.absoluteString}
}
struct BoxLine:Identifiable {
    let id:Int
    let name:String
    let episodes:[BoxEpisode]
}
struct BoxHit:Identifiable {
    let site:BoxSite
    let key:String
    let title:String
    let poster:URL?
    let note:String
    let year:String
    let info:String
    let lines:[BoxLine]
    var score:String = ""
    var id:String {site.id+"|"+key}
    var grouping:String {title.lowercased().filter{$0.isLetter || $0.isNumber}+"|"+year}
    static func str(_ value:Any?)->String {
        if let n=value as? NSNumber {return n.stringValue}
        return (value as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
    }
    static func link(_ raw:String,base:URL)->URL? {
        guard !raw.isEmpty else {return nil}
        var normalized=raw
        if raw.hasPrefix("/spider/"),raw.unicodeScalars.contains(where:{!$0.isASCII}){
            normalized=raw.addingPercentEncoding(withAllowedCharacters:.urlPathAllowed) ?? raw
        }
        guard let u=URL(string:normalized,relativeTo:base)?.absoluteURL else {return nil}
        if CatDevice.local(base) && CatDevice.local(u) && base.port == u.port {return u}
        guard let checked=Catalog.web(u.absoluteString) else {return nil}
        if LAN.local(checked) && !LAN.local(base) {return nil}
        return checked
    }
    static func parseLines(_ names:String,_ paths:String,base:URL,site:BoxSite?=nil)->[BoxLine] {
        let labels=names.components(separatedBy:"$$$")
        var output=[BoxLine]()
        for (i,line) in paths.components(separatedBy:"$$$").prefix(50).enumerated() {
            var episodes=[BoxEpisode](),seen=Set<String>()
            for token in line.components(separatedBy:"#").prefix(1500) {
                let part = str(token)
                let pair=part.split(separator:"$",maxSplits:1,omittingEmptySubsequences:false)
                let plain=part.lowercased().hasPrefix("https://") || part.lowercased().hasPrefix("http://") || part.hasPrefix("/") || part.hasPrefix("./") || part.hasPrefix("../")
                let raw=plain ? part:str(pair.last.map(String.init))
                guard !raw.isEmpty else {continue}
                let label=i<labels.count ? labels[i]:""
                let direct=raw.lowercased().hasPrefix("http") || raw.hasPrefix("/") || raw.hasPrefix(".") ||
                    (site?.type != 4 && ["m3u8","mp4","mkv","webm","flv","mov","ts"].contains(URLComponents(string:raw)?.path.components(separatedBy:".").last?.lowercased() ?? ""))
                let linkURL=direct ? link(raw,base:base):nil
                let usePlugin=(site?.plugin != nil && site?.plugin != "cms") || (site?.type==4 && !direct)
                let action:MediaAction?,u:URL
                if usePlugin {
                    let a=MediaAction(site:site,flag:label,raw:raw)
                    guard let synthetic=URL(string:a.key) else {continue}
                    u=synthetic;action=a
                } else if let linkURL {
                    u=linkURL
                    action=["html","htm","php","aspx","jsp"].contains(u.pathExtension.lowercased()) ? MediaAction(site:nil,flag:label,raw:u.absoluteString,web:true):nil
                } else {continue}
                guard seen.insert(u.absoluteString).inserted else {continue}
                let title=(!plain && pair.count==2) ? str(String(pair[0])):""
                episodes.append(BoxEpisode(name:title.isEmpty ? "正片":title,url:u,action:action))
            }
            if !episodes.isEmpty {output.append(BoxLine(id:i,name:i<labels.count && !labels[i].isEmpty ? labels[i]:"线路 \(i+1)",episodes:episodes))}
        }
        return output
    }
    static func linesForRow(_ row:[String:Any],site:BoxSite) -> [BoxLine] {
        let source = row["vod_play_from"] ?? row["play_from"]
        let value = row["vod_play_url"] ?? row["play_url"]
        let paths = (value as? [String])?.joined(separator:"$$$") ?? str(value)
        let flags = (source as? [String])?.joined(separator:"$$$") ?? str(source)
        let standard = parseLines(flags,paths,base:site.api,site:site)
        if !standard.isEmpty { return standard }
        let groups = (row["vod_play_list"] ?? row["play_list"] ?? value) as? [[String:Any]] ?? []
        var output = [BoxLine]()
        for (i,group) in groups.prefix(50).enumerated() {
            let player = group["player_info"] as? [String:Any]
            let flag = str(group["from"] ?? player?["from"] ?? group["name"])
            let label = str(player?["show"] ?? group["name"] ?? group["from"])
            let items = group["urls"] ?? group["episodes"] ?? group["url"]
            var episodes = [BoxEpisode]()
            var seen = Set<String>()
            for entry in ((items as? [Any]) ?? [str(items)]).prefix(1500) {
                let obj = entry as? [String:Any]
                let path = str(obj?["url"] ?? obj?["src"] ?? entry)
                guard !path.isEmpty else { continue }
                let title = str(obj?["name"] ?? obj?["title"])
                let part = title.isEmpty ? path : title + "$" + path
                for ep in parseLines(flag,part,base:site.api,site:site).first?.episodes ?? [] {
                    if seen.insert(ep.id).inserted { episodes.append(ep) }
                    if episodes.count >= 1500 { break }
                }
                if episodes.count >= 1500 { break }
            }
            if !episodes.isEmpty {
                let display = label.isEmpty ? (flag.isEmpty ? "线路 \(i+1)" : flag) : label
                output.append(BoxLine(id:i,name:display,episodes:episodes))
            }
        }
        return output
    }
    static func decode(_ data:Data,site:BoxSite,fallbackID:String?=nil) throws->[BoxHit] {
        let rows:[[String:Any]]
        if String(decoding:data.prefix(80),as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:"\u{feff}"))).hasPrefix("<") {
            let delegate=BoxXML(),p=XMLParser(data:data)
            p.delegate=delegate;p.shouldResolveExternalEntities=false
            guard p.parse() else {throw Issue("XML 格式无效")}
            rows=delegate.rows
        } else {
            var obj=try JSONSerialization.jsonObject(with:data,options:[.json5Allowed,.fragmentsAllowed])
            if let text=obj as? String {obj=try JSONSerialization.jsonObject(with:Data(text.utf8))}
            let dict=obj as? [String:Any]
            let nested=dict?["data"] as? [String:Any]
            let items=dict?["list"] ?? nested?["list"] ?? nested?["items"] ?? nested?["vod_list"]
            let value=items ?? dict?["items"] ?? dict?["vod_list"] ?? dict?["data"] ?? obj
            if let list=value as? [[String:Any]] {rows=list}
            else if let item=value as? [String:Any],item["vod_id"] != nil || item["id"] != nil || (fallbackID != nil && (item["vod_play_url"] != nil || item["play_url"] != nil || item["vod_play_list"] != nil || item["play_list"] != nil)) {rows=[item]}
            else {throw Issue("没有找到视频列表")}
        }
        var seen=Set<String>()
        return rows.prefix(200).compactMap { row in
            let returned=str(row["vod_id"] ?? row["id"])
            let key=returned.isEmpty && rows.count==1 ? (fallbackID ?? ""):returned
            let name=str(row["vod_name"] ?? row["name"] ?? row["title"])
            let title=name.isEmpty && fallbackID != nil ? "影片详情":name
            guard !key.isEmpty,!title.isEmpty,seen.insert(key).inserted else {return nil}
            let lines=linesForRow(row,site:site)
            let summary=str(row["vod_content"]).replacingOccurrences(of:"<[^>]+>",with:"",options:.regularExpression)
            return BoxHit(site:site,key:key,title:title,poster:link(str(row["vod_pic"] ?? row["pic"] ?? row["poster"]),base:site.api),note:str(row["vod_remarks"]),year:str(row["vod_year"]),info:summary,lines:lines,score:str(row["vod_score"] ?? row["rating"]))
        }
    }
    func continuationIndex(from current:Film, in line:BoxLine) -> Int? {
        let original = current.series ?? current.title
        guard original.trimmingCharacters(in:.whitespacesAndNewlines).localizedCaseInsensitiveCompare(title) == .orderedSame,
              current.position.isFinite, current.position > 0 else { return nil }
        if let previousYear = current.year, let nextYear = Int(year), previousYear != nextYear { return nil }
        if let episode = current.episode {
            let target = EpisodeNumber(season:current.season ?? 1,episode:episode)
            // For TVBox, unnumbered labels get a display index only. It is unsafe to match that index across sites.
            if current.source?.hasPrefix("box:") == true, EpisodeNumber.parse(current.title) != target { return nil }
            let indices = line.episodes.indices.filter { EpisodeNumber.parse(line.episodes[$0].name) == target }
            return indices.count == 1 ? indices.first : nil
        }
        guard current.series == nil, line.episodes.count == 1,
              EpisodeNumber.parse(line.episodes[0].name) == nil else { return nil }
        return 0
    }
    private static func routeKey(_ text:String) -> String {
        if let n = EpisodeNumber.parse(text) { return "number:\(n.season):\(n.episode)" }
        return "title:" + text.lowercased()
    }
    func films(_ line:BoxLine)->[Film] {
        let multiple=line.episodes.count>1
        let indexes = lines.map { route -> [String:BoxEpisode] in
            var index = [String:BoxEpisode]()
            var ambiguous = Set<String>()
            for entry in route.episodes {
                let key = Self.routeKey(entry.name)
                if index.updateValue(entry,forKey:key) != nil { ambiguous.insert(key) }
            }
            for key in ambiguous { index[key] = nil }
            return index
        }
        return line.episodes.enumerated().map { i,ep in
            let number = EpisodeNumber.parse(ep.name)
            let routeKey = Self.routeKey(ep.name)
            var f=Film(title:multiple ? ep.name:title,group:site.name,address:ep.url.absoluteString,poster:poster,source:"box:"+site.id,summary:info)
            if multiple {
                f.series=title;f.seriesID=key+"|"+String(line.id);f.season=number?.season ?? 1
                f.episode=number?.episode ?? i+1
            }
            f.year=Int(year);f.action=ep.action
            var seen=Set<String>()
            f.routes=lines.enumerated().compactMap { j,l in
                let single = !multiple && l.episodes.count == 1 && number == nil && EpisodeNumber.parse(l.episodes[0].name) == nil
                let match = l.id == line.id ? ep : (indexes[j][routeKey] ?? (single ? l.episodes.first : nil))
                guard let m=match,seen.insert(m.id).inserted else {return nil}
                return PlayLink(name:l.name,url:m.url,action:m.action)
            }
            return f
        }
    }
}

final class BoxXML:NSObject,XMLParserDelegate {
    var categories = [BoxSite.Category]()
    private var categoryID: String?
    private var inClass = false
    var rows=[[String:Any]](),fields=[String:Any](),labels=[String](),paths=[String](),buffer=""
    let mapping=["id":"vod_id","name":"vod_name","pic":"vod_pic","note":"vod_remarks","year":"vod_year","des":"vod_content"]
    func parser(_ parser:XMLParser,didStartElement name:String,namespaceURI:String?,qualifiedName:String?,attributes:[String:String]) {
        buffer=""
        if name=="class" { inClass=true }
        if inClass && name=="ty" { categoryID = attributes["id"] }
        if name=="video" {fields=[:];labels=[];paths=[]}
        if name=="dd" {labels.append(attributes["flag"] ?? "")}
    }
    func parser(_ parser:XMLParser,foundCharacters text:String){buffer+=text}
    func parser(_ parser:XMLParser,foundCDATA data:Data){buffer+=String(decoding:data,as:UTF8.self)}
    func parser(_ parser:XMLParser,didEndElement name:String,namespaceURI:String?,qualifiedName:String?) {
        if name=="class" { inClass=false }
        if name=="ty", let id = categoryID {
            categoryID = nil
            let title = BoxHit.str(buffer)
            if categories.count < 100 && !id.isEmpty && !title.isEmpty && !categories.contains(where: { $0.id == id }) {
                categories.append(BoxSite.Category(id:id,name:title))
            }
        }
        if let k=mapping[name] {fields[k]=buffer}
        if name=="dd" {paths.append(buffer.trimmingCharacters(in:.whitespacesAndNewlines))}
        if name=="video" {
            fields["vod_play_from"]=labels.joined(separator:"$$$")
            fields["vod_play_url"]=paths.joined(separator:"$$$")
            rows.append(fields)
        }
    }
}

final class BoxCatalog:ObservableObject {
    @Published var feeds: [BoxFeed] = BoxCatalog.loadSaved() {
        didSet {UserDefaults.standard.set(try? JSONEncoder().encode(feeds),forKey:"box.feeds")}
    }
    private func catalog(activeOnly: Bool) -> [BoxSite] {
        var names = [String: Int]()
        var labels = [String: Int]()
        for feed in feeds {
            labels[feed.name, default: 0] += 1
            for site in feed.sites { names[site.name, default: 0] += 1 }
        }
        var seen = Set<String>()
        var entries = [BoxSite]()
        for feed in feeds {
            if activeOnly && feed.profile?.allowed == false { continue }
            let label = labels[feed.name] == 1 ? feed.name : feed.name + " " + String(feed.id.uuidString.prefix(4))
            for var site in feed.sites where (!activeOnly || site.enabled) && seen.insert(site.id).inserted {
                if names[site.name, default: 0] > 1 {
                    site.name = label + " · " + site.name
                }
                entries.append(site)
            }
        }
        return entries
    }
    var active: [BoxSite] { catalog(activeOnly: true) }
    var directory: [BoxSite] { catalog(activeOnly: false) }
    func searchSites(_ scope: String) -> [BoxSite] {
        guard scope != "local" else { return [] }
        let available = active.filter(\.supportsSearch)
        if scope.isEmpty { return available }
        if let feed = feeds.first(where: { "feed:" + $0.id.uuidString == scope }) {
            let ids = Set(feed.sites.map(\.id))
            return available.filter { ids.contains($0.id) }
        }
        return available.filter { $0.id == scope }
    }
    @Published private(set) var failures = [UUID:String]()
    @Published private(set) var refreshing = Set<UUID>()

    @MainActor func refresh(_ feed: BoxFeed) async {
        guard feed.profile?.allowed != false, refreshing.insert(feed.id).inserted else { return }
        defer { refreshing.remove(feed.id) }
        do {
            let value = try await loadSubscription(feed.url.absoluteString, feed.name)
            try Task.checkCancellation()
            guard let index = feeds.firstIndex(where: { $0.id == feed.id }),
                  feeds[index].profile?.allowed != false else { return }
            let merged = try feeds[index].mergingRefresh(value)
            feeds[index] = merged
            failures[feed.id] = nil
        } catch {
            guard !Task.isCancelled, feeds.contains(where: { $0.id == feed.id }) else { return }
            failures[feed.id] = error is ManualSource ? "请单独添加并授权本机源。" : error.localizedDescription
        }
    }
    func clearFailure(_ id: UUID) { failures[id] = nil }

    @MainActor func subscribe(_ raw:String,_ name:String, externalServer: String? = nil) async throws->String {
        let feed = try await loadSubscription(raw, name, externalServer: externalServer)
        try Task.checkCancellation()
        return save(feed, checksum: Catalog.web(raw)?.pathExtension.lowercased() == "md5")
    }
    @MainActor private func loadSubscription(_ raw:String,_ name:String, externalServer: String? = nil) async throws -> BoxFeed {
        guard let u=Catalog.web(raw) else {throw Issue("请输入 HTTPS 或局域网 HTTP 订阅地址。")}
        var rawData=try await BoxFeed.get(u)
        let checksum=u.pathExtension.lowercased()=="md5"
        let scriptURL=checksum ? u.deletingPathExtension():u
        var digest:String?
        if checksum {
            let expected=String(decoding:rawData.prefix(256),as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
            rawData=try await BoxFeed.get(scriptURL)
            let hash=Insecure.MD5.hash(data:rawData).map{String(format:"%02x",$0)}.joined()
            guard expected==hash else {throw Issue("文件与发布的 MD5 不一致，请稍后刷新。")}
            digest=hash
        }
        var feed:BoxFeed
        if scriptURL.pathExtension.lowercased()=="js" {
            let code=String(decoding:rawData.prefix(1500000),as:UTF8.self)
            let cat = ManualSource.recognizes(rawData)
            if cat && externalServer == nil {
                let source = ManualSource(url: u, name: name)
                guard let profile = feeds.first(where: { $0.url == u })?.profile, profile.allowed else {
                    throw source
                }
                feed = try await source.fetch(using: profile)
            } else if cat || code.contains("node:fs") || code.contains("require('fs')") || code.contains("require(\"fs\")") {
                guard let server = externalServer.flatMap(Catalog.web) else {
                    throw Issue("此脚本需要外部服务，请填写服务地址或直接订阅 /config。")
                }
                let endpoint = server.lastPathComponent == "config" ? server : server.appendingPathComponent("config")
                let data = try await BoxFeed.get(endpoint)
                feed = try BoxFeed.parse(data, base: endpoint, name: name)
                feed.url = feeds.contains(where: { $0.url == u && !$0.runsLocally }) ? u : endpoint
            } else {
                let label=name.isEmpty ? scriptURL.lastPathComponent:name
                let site=BoxSite(name:label,api:scriptURL,type:3,enabled:false,plugin:"js",digest:digest)
                feed=BoxFeed(name:label,url:u,sites:[site],skipped:0)
            }
        } else {
            let root = try BoxFeed.configuration(rawData)
            if root["sites"] == nil, root["video"] == nil, let children = root["urls"] as? [Any] {
                var all=[BoxSite](),seen=Set<String>(),skipped=max(0,children.count-10)
                for child in children.prefix(10) {
                    try Task.checkCancellation()
                    let path = BoxHit.str((child as? [String:Any])?["url"] ?? child)
                    guard let url=BoxHit.link(path,base:u),let data=try? await BoxFeed.get(url),let f=try? BoxFeed.parse(data,base:url,name:"") else {skipped+=1;continue}
                    all+=f.sites.filter{seen.insert($0.id).inserted};skipped+=f.skipped
                }
                guard !all.isEmpty else {throw Issue("多仓配置没有可用子订阅。")}
                feed=BoxFeed(name:name.isEmpty ? (u.host ?? "多仓"):name,url:u,sites:Array(all.prefix(200)),skipped:skipped+max(0,all.count-200))
            } else {feed=try BoxFeed.parseRoot(root,base:u,name:name)}
        }
        try Task.checkCancellation()
        return feed
    }
    @MainActor func save(_ value: BoxFeed, checksum: Bool) -> String {
        var feed = value
        let u = feed.url
        for n in feed.sites.indices {feed.sites[n].enabled=true}
        if let i=feeds.firstIndex(where:{$0.url==u}) {
            feed.id=feeds[i].id
            let scoped = feeds[i].sites.first?.owner != nil
            if scoped { for n in feed.sites.indices { feed.sites[n].owner = feed.id } }
            let states=Dictionary(uniqueKeysWithValues:feeds[i].sites.map{($0.id,$0.enabled)})
            for n in feed.sites.indices {if let value=states[feed.sites[n].id] {feed.sites[n].enabled=value}}
            if let old = feeds[i].profile, old.port != feed.profile?.port { old.revoke() }
            failures[feed.id] = nil
            feeds[i]=feed
        } else {
            for n in feed.sites.indices { feed.sites[n].owner = feed.id }
            feeds.append(feed)
        }
        return (checksum ? "MD5 一致 · ":"")+"已导入 \(feed.sites.count) 个站点，跳过 \(feed.skipped) 个。"
    }
}


// Keep the last working providers near the front while rotating untried sites.
struct HomeRotation {
    private var offset = 0
    mutating func next(_ sites: [BoxSite], previous: Set<String>, limit: Int = 12) -> [BoxSite] {
        guard !sites.isEmpty, limit > 0 else { return [] }
        let sorted = sites.sorted { $0.priority < $1.priority }
        var kinds = Set<String>()
        let diverse = sorted.filter { kinds.insert(String($0.name.split(separator: "|").last ?? "")).inserted }
        var ids = Set<String>()
        let pool = (Array(diverse.prefix(4)) + sorted).filter { ids.insert($0.id).inserted }
        let start = offset % pool.count
        var batch = Array(sorted.filter { previous.contains($0.id) }.prefix(min(3, limit)))
        var included = Set(batch.map(\.id))
        for step in 0..<pool.count where batch.count < limit {
            let index = (start + step) % pool.count
            if included.insert(pool[index].id).inserted { batch.append(pool[index]) }
            offset = (index + 1) % pool.count
        }
        return batch
    }
}
