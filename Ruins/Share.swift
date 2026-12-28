import Foundation
#if canImport(AMSMB2)
import AMSMB2
#endif

enum LAN {
    static func local(_ u:URL)->Bool {
        guard let host=u.host?.lowercased(),!host.isEmpty else {return false}
        if host.hasSuffix(".local"),host.count>6 {return true}
        let parts=host.split(separator:".",omittingEmptySubsequences:false)
        let a=parts.compactMap {UInt8($0)}
        guard a.count==4,parts.count==4,a.map({String($0)}).joined(separator:".")==host else {return false}
        return a[0]==10 || (a[0]==192 && a[1]==168) || (a[0]==172 && (16...31).contains(a[1]))
    }
    static func share(_ input:String)->URL? {
        let raw=input.trimmingCharacters(in:.whitespacesAndNewlines)
        guard let u=URL(string:raw) ?? raw.addingPercentEncoding(withAllowedCharacters:.urlFragmentAllowed).flatMap({URL(string:$0)}),
              u.scheme=="smb",u.host != nil,u.user==nil,u.password==nil,u.query==nil,u.fragment==nil,
              u.pathComponents.count>=2,!u.pathComponents.contains(".."),!u.path.contains("\\") else {return nil}
        return u
    }
    static func select(_ movie:URL,_ files:[URL])->URL? {
        let stem=movie.deletingPathExtension().lastPathComponent.lowercased()
        let suffix=[".zh-hans",".zh-cn",".chs",".zh",".简中","",".cht",".zh-hant",".en"]
        let choices=files.filter {["srt","vtt"].contains($0.pathExtension.lowercased())}
        for suffix in suffix {
            if let hit=choices.first(where:{$0.deletingPathExtension().lastPathComponent.lowercased()==stem+suffix}) {return hit}
        }
        return nil
    }
}
struct ShareLogin:Codable {
    var user:String
    var password:String
    static func read(_ server:Server,_ secret:String?=nil)throws->ShareLogin {
        guard let raw=secret ?? Vault.read(server.key) else {throw Issue("请重新登录 SMB。")}
        return try JSONDecoder().decode(Self.self,from:Data(raw.utf8))
    }
}

#if canImport(AMSMB2)
final class Share {
    let server:Server
    let manager:SMB2Manager
    let share:String
    init(_ s:Server,_ secret:String?=nil)throws {
        let login=try ShareLogin.read(s,secret)
        var parts=URLComponents(url:s.base,resolvingAgainstBaseURL:false)
        parts?.path=""
        guard s.base.pathComponents.count>=2,let root=parts?.url,
              let m=SMB2Manager(url:root,credential:URLCredential(user:login.user.isEmpty ? "guest":login.user,password:login.password,persistence:.forSession)) else {throw Issue("无效的 SMB 地址。")}
        share=s.base.pathComponents[1]
        server=s;manager=m
    }
    func connect() async throws {try await manager.connectShare(name:share)}
    func close() {let m=manager;Task {try? await m.disconnectShare()}}
    func path(_ u:URL)throws->String {
        guard u.scheme=="smb",u.host==server.base.host,u.port==server.base.port,
              u.pathComponents.starts(with:server.base.pathComponents),!u.pathComponents.contains(".."),!u.path.contains("\\") else {throw Issue("路径不在共享目录内。")}
        return "/"+u.pathComponents.dropFirst(2).joined(separator:"/")
    }
    func scan() async throws ->[Film] {
        try await connect()
        defer {close()}
        var todo=[server.base],seen=Set<String>(),out=[Film]()
        while let dir=todo.popLast() {
            try Task.checkCancellation()
            guard seen.insert(dir.path).inserted else {continue}
            guard seen.count<=300 else {throw Issue("超过 300 个子目录，请改用更具体的共享路径。")}
            let rows=try await manager.contentsOfDirectory(atPath:path(dir))
            var files=[URL]()
            for row in rows {
                guard let name=row[.nameKey] as? String,!name.hasPrefix("."),!name.contains("/"),!name.contains("\\") else {continue}
                let child=dir.appendingPathComponent(name)
                let type=row[.fileResourceTypeKey] as? URLFileResourceType
                if type == .directory {todo.append(child)}
                if type == .regular {files.append(child)}
            }
            for u in files where Film.formats.contains(u.pathExtension.lowercased()) {
                var f=Film(title:u.deletingPathExtension().lastPathComponent,group:dir.lastPathComponent,address:server.key+u.path,source:server.key)
                f.remote=u;f.detectEpisode();f.sidecar=LAN.select(u,files)
                out.append(f)
            }
        }
        return out
    }
    func read(_ u:URL,_ range:Range<Int64>) async throws ->Data {
        try await manager.contents(atPath:path(u),range:range)
    }
    func size(_ u:URL) async throws ->Int64 {
        let item=try await manager.attributesOfItem(atPath:path(u))
        guard let n=item[.fileSizeKey] as? NSNumber else {throw Issue("无法读取 SMB 文件长度。")}
        return n.int64Value
    }
}
#endif
