import Foundation

struct SubFile:Identifiable {
    let id:Int
    let label:String
    let language:String
    let title:String
    let year:Int?
    let season:Int?
    let episode:Int?
    let downloads:Int
    let featureID:Int?
    static func parse(_ data:Data) throws->[SubFile] {
        guard let obj=try JSONSerialization.jsonObject(with:data) as? [String:Any],let rows=obj["data"] as? [[String:Any]] else {throw Issue("字幕服务响应不完整。")}
        var result=[SubFile](),ids=Set<Int>()
        for row in rows {
            guard let a=row["attributes"] as? [String:Any],let files=a["files"] as? [[String:Any]] else {continue}
            let info=a["feature_details"] as? [String:Any] ?? [:]
            let parent=BoxHit.str(info["parent_title"])
            let title=parent.isEmpty ? BoxHit.str(info["title"]):parent
            for f in files {
                guard let n=Int(BoxHit.str(f["file_id"])),ids.insert(n).inserted else {continue}
                let name=BoxHit.str(f["file_name"])
                result.append(SubFile(id:n,label:name.isEmpty ? BoxHit.str(a["release"]):name,language:BoxHit.str(a["language"]),title:title,year:Int(BoxHit.str(info["year"])),season:Int(BoxHit.str(info["season_number"])),episode:Int(BoxHit.str(info["episode_number"])),downloads:Int(BoxHit.str(a["download_count"])) ?? 0,featureID:Int(BoxHit.str(info["feature_id"]))))
            }
        }
        return result.sorted{$0.downloads>$1.downloads}
    }
    static func term(_ f:Film)->String {
        let raw=f.series ?? f.title
        let trimmed=raw.replacingOccurrences(of:#"(?i)[ ._\[(]+(?:19\d\d|20\d\d|720p|1080p|2160p|4k|bluray|web-dl|x26[45]).*"#,with:"",options:.regularExpression)
        return trimmed.replacingOccurrences(of:".",with:" ").replacingOccurrences(of:"_",with:" ").trimmingCharacters(in:.whitespacesAndNewlines)
    }
    static func normalized(_ text:String)->String {text.lowercased().filter{$0.isLetter || $0.isNumber}}
    static func best(_ matches:[SubFile],_ film:Film,language:String)->SubFile? {
        let name=normalized(term(film))
        guard !name.isEmpty else {return nil}
        let candidates=matches.filter{ row in
            guard row.language==language,normalized(row.title)==name else {return false}
            if let e=film.episode {return row.episode==e && row.season==(film.season ?? 1)}
            if film.series != nil || (row.episode ?? 0)>0 {return false}
            return film.year==nil || row.year==film.year
        }
        guard let first=candidates.first else {return nil}
        if candidates.count>1 && (first.featureID==nil || !candidates.allSatisfy({$0.featureID==first.featureID})) {return nil}
        return first
    }
}

enum OpenSubs {
    static let base=URL(string:"https://api.opensubtitles.com/api/v1")!
    static func request(_ path:String,_ params:[String:String]=[:],body:[String:Any]?=nil) async throws->Data {
        guard let key=Vault.read("opensubs"),!key.isEmpty else {throw Issue("请先在设置中保存 OpenSubtitles API Key。")}
        var c=URLComponents(url:base.appendingPathComponent(path),resolvingAgainstBaseURL:false)!
        if !params.isEmpty {c.queryItems=params.keys.sorted().map{URLQueryItem(name:$0,value:params[$0])}}
        guard let u=c.url else {throw Issue("字幕查询地址无效。")}
        var r=URLRequest(url:u,timeoutInterval:15)
        r.setValue(key,forHTTPHeaderField:"Api-Key")
        r.setValue("Ruins v1.0.0",forHTTPHeaderField:"User-Agent")
        r.setValue("application/json",forHTTPHeaderField:"Accept")
        if let body {
            r.httpMethod="POST";r.setValue("application/json",forHTTPHeaderField:"Content-Type")
            r.httpBody=try JSONSerialization.data(withJSONObject:body)
        }
        let (data,res)=try await Net.client.data(for:r)
        guard let response=res as? HTTPURLResponse else {throw Issue("字幕服务不可用。")}
        switch response.statusCode {
        case 200...299:return data
        case 401,403:throw Issue("字幕服务拒绝访问，请核对 API Key 和账号权限。")
        case 406,429:throw Issue("字幕下载额度或请求频率已达限制，请稍后再试。")
        default:throw Issue("字幕服务返回 HTTP \(response.statusCode)")
        }
    }
    static func search(_ query:String,language:String,season:Int?,episode:Int?,year:Int?) async throws->[SubFile] {
        var p=["query":query,"languages":language,"order_by":"download_count","order_direction":"desc"]
        if let episode {p["episode_number"]=String(episode);p["season_number"]=String(season ?? 1)}
        else if let year {p["year"]=String(year)}
        return try SubFile.parse(try await request("subtitles",p))
    }
    static func load(_ row:SubFile) async throws->[Cue] {
        let data=try await request("download",body:["file_id":row.id,"sub_format":"srt"])
        guard let info=try JSONSerialization.jsonObject(with:data) as? [String:Any],let link=info["link"] as? String,let u=Catalog.web(link),u.scheme=="https" else {throw Issue("未取得有效字幕下载地址。")}
        var request=URLRequest(url:u,timeoutInterval:20)
        request.setValue("Ruins v1.0.0",forHTTPHeaderField:"User-Agent")
        return try Tracks.parse(try await Tracks.fetch(request,redirect:true),chat:false)
    }
    static func auto(_ f:Film,language:String) async throws->[Cue] {
        let matches=try await search(SubFile.term(f),language:language,season:f.season,episode:f.episode,year:f.year)
        guard let row=SubFile.best(matches,f,language:language) else {throw Issue("未找到唯一匹配的作品，可手动选择字幕。")}
        try Task.checkCancellation()
        return try await load(row)
    }
}
