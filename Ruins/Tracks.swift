import Foundation
import CryptoKit

final class TrackXML:NSObject,XMLParserDelegate {
    var text="",time:Double?
    var items=[Cue]()
    func parser(_ parser:XMLParser,didStartElement name:String,namespaceURI:String?,qualifiedName:String?,attributes:[String:String]) {
        guard name=="d" else {return}
        time=Double(attributes["p"]?.components(separatedBy:",").first ?? "");text=""
    }
    func parser(_ parser:XMLParser,foundCharacters string:String) {if time != nil {text+=string}}
    func parser(_ parser:XMLParser,didEndElement name:String,namespaceURI:String?,qualifiedName:String?) {
        if name=="d",let t=time,let cue=Tracks.comment(t,text) {items.append(cue)}
        if name=="d" {time=nil}
    }
}
enum Tracks {
    static func comment(_ t:Double,_ raw:String)->Cue? {
        let text=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard t.isFinite,t>=0,t<1e7,!text.isEmpty else {return nil}
        return Cue(start:t,end:t+6,text:String(text.prefix(80)))
    }
    static func parse(_ data:Data,chat:Bool) throws->[Cue] {
        guard data.count<=6_000_000,let body=String(data:data,encoding:.utf8) else { throw Issue("请提供 6 MB 内的 UTF-8 文件。") }
        let clean=body.replacingOccurrences(of:"\u{feff}",with:"").trimmingCharacters(in:.whitespacesAndNewlines)
        if !chat {
            let text=clean.replacingOccurrences(of:"\r",with:"").replacingOccurrences(of:#"(?m)(-->[ \t]*[\d:.,]+)[ \t]+[^\n]*"#,with:"$1",options:.regularExpression)
                .replacingOccurrences(of:"<[^>\n]+>",with:"",options:.regularExpression)
            return try Cue.parse(text,comments:false)
        }
        var items=[Cue]()
        if clean.hasPrefix("<") {
            let parser=XMLParser(data:data),delegate=TrackXML()
            parser.delegate=delegate;parser.shouldResolveExternalEntities=false
            guard parser.parse() else {throw Issue("弹幕 XML 格式有误。")}
            items=delegate.items
        } else if clean.hasPrefix("[") || clean.hasPrefix("{") {
            let value=try JSONSerialization.jsonObject(with:data)
            let rows=(value as? [String:Any])?["comments"] as? [[String:Any]] ?? value as? [[String:Any]] ?? []
            for row in rows {
                let t=Double((row["p"] as? String)?.components(separatedBy:",").first ?? "") ?? (row["time"] as? NSNumber)?.doubleValue
                if let t,let text=(row["m"] ?? row["text"]) as? String,let cue=comment(t,text){items.append(cue)}
            }
        } else {items=try Cue.parse(clean,comments:true)}
        guard !items.isEmpty else {throw Issue("没有找到有效弹幕。")}
        return Array(items.sorted{$0.start<$1.start}.prefix(20000))
    }
    static func fetch(_ request:URLRequest,redirect:Bool=false,client:URLSession=Net.client) async throws ->Data {
        let (bytes,response)=try await client.bytes(for:request)
        if redirect,let http=response as? HTTPURLResponse,(300...399).contains(http.statusCode),let location=http.value(forHTTPHeaderField:"Location"),let u=Catalog.web(location),u.scheme=="https" {
            bytes.task.cancel()
            return try await fetch(URLRequest(url:u))
        }
        try Net.check(response)
        var data=Data()
        for try await byte in bytes.prefix(6_000_001){data.append(byte)}
        guard data.count<=6_000_000 else {throw Issue("字幕或弹幕文件过大。")}
        return data
    }
    static func download(_ u:URL,server:Server?,chat:Bool) async throws->[Cue] {
        #if canImport(AMSMB2)
        if let server,server.kind == .smb,u.scheme=="smb" {
            let share=try Share(server)
            try await share.connect()
            defer {share.close()}
            let size=try await share.size(u)
            guard size>0,size<=6_000_000 else {throw Issue("字幕文件大小不合适。")}
            return try parse(try await share.read(u,0..<size),chat:chat)
        }
        #endif
        guard Catalog.web(u.absoluteString) != nil else {throw Issue("地址不受支持。")}
        let request=try server?.request(u) ?? URLRequest(url:u)
        return try parse(try await fetch(request,redirect:server==nil),chat:chat)
    }
    private struct Media: Decodable {
        struct Source: Decodable {
            let Id: String?
            let MediaStreams: [Stream]?
        }
        struct Stream: Decodable {
            let Index: Int?
            let Language: String?
            let Codec: String?
            let IsTextSubtitleStream: Bool?
            let kind: String?
            enum CodingKeys: String, CodingKey {
                case Index, Language, Codec, IsTextSubtitleStream
                case kind = "Type"
            }
            var isText: Bool {
                let supported = ["srt", "subrip", "ssa", "ass", "webvtt", "vtt"]
                return kind == "Subtitle" && (IsTextSubtitleStream == true || supported.contains(Codec?.lowercased() ?? ""))
            }
            var chinese: Bool {
                let code = Language?.lowercased() ?? ""
                return ["chi", "zho", "zh", "chs", "cht"].contains(code) || code.hasPrefix("zh-")
            }
        }
        let MediaSources: [Source]?
    }

    static func subtitle(_ film: Film, _ server: Server?) async throws -> [Cue] {
        if let url = film.sidecar { return try await download(url, server: server, chat: false) }
        var candidates = [URL]()
        if let server, [.emby, .jelly].contains(server.kind), let user = server.uid,
           let item = film.address.split(separator: "/").last {
            let path = "Users/\(user)/Items/\(item)"
            let url = try Net.endpoint(server.base, path, ["Fields": "MediaSources,MediaStreams"])
            let bytes = try await Net.data(server.request(url))
            let media = try JSONDecoder().decode(Media.self, from: bytes)
            var fallback = [URL]()
            for source in media.MediaSources ?? [] {
                guard let id = source.Id else { continue }
                for stream in source.MediaStreams ?? [] where stream.isText {
                    guard let index = stream.Index else { continue }
                    let route = "Videos/\(item)/\(id)/Subtitles/\(index)/Stream.srt"
                    let link = try Net.endpoint(server.base, route)
                    if stream.chinese { candidates.append(link) } else { fallback.append(link) }
                }
            }
            candidates += fallback
        } else if server == nil, !film.local, !film.demo, let url = film.url,
                  url.query == nil, Film.formats.contains(film.format) {
            candidates = ["zh.srt", "srt", "vtt"].map { url.deletingPathExtension().appendingPathExtension($0) }
        }
        for url in candidates.prefix(6) {
            try Task.checkCancellation()
            let result = try? await download(url, server: server, chat: false)
            if let result { return result }
        }
        throw Issue("没有匹配的字幕，请导入 SRT 或 VTT 文件。")
    }
}

enum BulletAPI {
    struct Episode:Decodable {let episodeId:Int;let episodeTitle:String?}
    struct Show:Decodable {let animeTitle:String;let episodes:[Episode]?}
    struct ResultList:Decodable {let animes:[Show]?}
    struct Pick:Identifiable {let id:Int;let name:String}
    static func send(_ path:String,_ params:[String:String]) async throws ->Data {
        guard let raw=Vault.read("dan-keys"),let pair=try? JSONDecoder().decode([String].self,from:Data(raw.utf8)),pair.count==2 else {throw Issue("请先在设置中保存弹弹play 应用凭据，或使用弹幕文件链接。")}
        let u=try Net.endpoint(URL(string:"https://api.dandanplay.net")!,path,params)
        var r=URLRequest(url:u)
        let stamp=String(Int(Date().timeIntervalSince1970))
        let digest=SHA256.hash(data:Data((pair[0]+stamp+u.path+pair[1]).utf8))
        r.setValue(pair[0],forHTTPHeaderField:"X-AppId")
        r.setValue(stamp,forHTTPHeaderField:"X-Timestamp")
        r.setValue(Data(digest).base64EncodedString(),forHTTPHeaderField:"X-Signature")
        return try await Tracks.fetch(r,redirect:true)
    }
    static func search(_ text:String,_ episode:String) async throws->[Pick] {
        var params=["anime":text]
        if !episode.isEmpty {params["episode"]=episode}
        let result=try JSONDecoder().decode(ResultList.self,from:try await send("api/v2/search/episodes",params))
        return (result.animes ?? []).flatMap { show in (show.episodes ?? []).map{Pick(id:$0.episodeId,name:show.animeTitle+" · "+($0.episodeTitle ?? String($0.episodeId)))} }
    }
    static func comments(_ id:Int) async throws->[Cue] {
        try Tracks.parse(try await send("api/v2/comment/\(id)",["withRelated":"true","chConvert":"1"]),chat:true)
    }
}
