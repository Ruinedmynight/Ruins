import Foundation
import Combine

struct Film: Identifiable, Codable {
    var id = UUID()
    var title: String
    var group: String
    var address: String
    var poster: URL? = nil
    var local = false
    var favorite = false
    var position = 0.0
    var duration = 0.0
    var watched: Date? = nil
    var subtitles: [Cue] = []
    var comments: [Cue] = []
    var source: String?
    var summary: String?
    var muteAutoSub:Bool?
    var muteAutoChat:Bool?
    var routes:[PlayLink]?
    var action:MediaAction?
    var sidecar:URL?
    var commentURL:URL?
    var remote:URL?
    var series:String?
    var seriesID:String?
    var season:Int?
    var episode:Int?
    var year:Int?
    var ext:String?
    var externalPoster:Bool?
    var externalSummary:Bool?
    var demo: Bool { address.hasPrefix("isle") && !local }
    var url: URL? {
        if let remote {return remote}
        if demo { return Bundle.main.url(forResource: address, withExtension: "mp4") }
        if !local,let u=URL(string:address),CatDevice.local(u),u.path.hasPrefix("/spider/"),u.pathComponents.contains("proxy") {return u}
        return local ? Library.folder.appendingPathComponent(address) : Catalog.web(address)
    }
    var timeText: String {
        let s = Int(position > 0 ? position : duration)
        return String(format: "%02d:%02d", s/60, s%60)
    }
}

struct Cue: Codable {
    let start: Double
    let end: Double
    let text: String

    static func parse(_ raw: String, comments: Bool) throws -> [Cue] {
        let data = raw.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\u{feff}", with: "")
        func clock(_ input: String) -> Double? {
            let parts = input.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":")
            let nums = parts.compactMap { Double($0) }
            guard nums.count == parts.count, !nums.isEmpty, nums.allSatisfy({ $0.isFinite && $0 >= 0 && $0 < 1e7 }), nums.count <= 3 else { return nil }
            return nums.reduce(0) { $0 * 60 + $1 }
        }
        var cues: [Cue] = []
        for block in data.components(separatedBy: comments ? "\n" : "\n\n") {
            if comments {
                let pair = block.split(separator: "|", maxSplits: 1)
                if pair.count == 2, let t = clock(String(pair[0])) {
                    cues.append(Cue(start: t, end: t + 6, text: String(pair[1].prefix(80))))
                }
            } else {
                let lines = block.components(separatedBy: "\n")
                guard let i = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
                let times = lines[i].components(separatedBy: "-->")
                if times.count == 2, let a = clock(times[0]), let b = clock(times[1]), b > a, i+1 < lines.count {
                    cues.append(Cue(start: a, end: b, text: lines.dropFirst(i+1).joined(separator: "\n")))
                }
            }
        }
        guard !cues.isEmpty else { throw Issue("未找到有效的时间轴，请检查文件格式。") }
        return cues.sorted { $0.start < $1.start }
    }
}

struct Issue: LocalizedError {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum Catalog {
    private struct Item: Decodable {
        var url: String
        var title: String?
        var group: String?
        var poster: String?
        var summary: String?
        var series: String?
        var season: Int?
        var episode: Int?
        var year: Int?
        var subtitle: String?
        var danmaku: String?

        func film() -> Film? {
            guard let link = Catalog.web(url) else { return nil }
            let label = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let fallback = link.lastPathComponent.isEmpty ? "未命名" : link.lastPathComponent
            return Film(title: label.isEmpty ? fallback : label, group: group ?? "网络片单",
                        address: link.absoluteString, poster: poster.flatMap(Catalog.web),
                        summary: summary, sidecar: subtitle.flatMap(Catalog.web),
                        commentURL: danmaku.flatMap(Catalog.web), series: series,
                        season: season, episode: episode, year: year)
        }
    }

    static func web(_ input: String) -> URL? {
        guard let url = URL(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        switch url.scheme?.lowercased() {
        case "https": return url
        case "http" where LAN.local(url): return url
        default: return nil
        }
    }

    private static func channels(_ text: String) throws -> [Item] {
        var rows = [Item]()
        var pending = Item(url: "")
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXT-X-") { throw Issue("HLS 地址请用视频直链打开。") }
            if line.hasPrefix("#EXTINF:") {
                var quoted = false
                let split = line.firstIndex { char in
                    if char == "\"" { quoted.toggle() }
                    return !quoted && char == ","
                }
                let tags = line[..<(split ?? line.endIndex)]
                func value(_ name: String) -> String? {
                    guard let match = tags.range(of: name + "=\"", options: .caseInsensitive) else { return nil }
                    return String(tags[match.upperBound...].prefix { $0 != "\"" })
                }
                pending = Item(url: "", title: split.map { String(line[line.index(after: $0)...]) } ?? value("tvg-name"),
                               group: value("group-title"), poster: value("tvg-logo"))
            } else if !line.isEmpty && !line.hasPrefix("#") {
                pending.url = line
                rows.append(pending)
                pending = Item(url: "")
            }
        }
        return rows
    }

    static func read(_ data: Data) throws -> [Film] {
        guard data.count <= 4_000_000, let text = String(data: data, encoding: .utf8) else {
            throw Issue("请选择不超过 4 MB 的 UTF-8 片单。")
        }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}")))
        let rows: [Item]
        if body.hasPrefix("[") { rows = try JSONDecoder().decode([Item].self, from: Data(body.utf8)) }
        else { rows = try channels(body) }
        var seen = Set<String>()
        let valid = rows.compactMap { $0.film() }.filter { seen.insert($0.address).inserted }
        guard !valid.isEmpty else { throw Issue("片单中没有 HTTPS 或局域网 HTTP 视频。") }
        return valid
    }
}

struct Archive: Codable {
    var films: [Film] = []
    var servers: [Server] = []
    var seeded = false

    enum Merge { case insert, refresh(String), playback }

    mutating func merge(_ incoming: [Film], as mode: Merge) throws {
        var offsets = Dictionary(films.indices.map { (films[$0].address, $0) },
                                 uniquingKeysWith: { first, _ in first })
        var changed = false
        for var row in incoming {
            row.detectEpisode()
            if case let .refresh(source) = mode { row.source = source }
            guard let i = offsets[row.address] else {
                offsets[row.address] = films.count
                films.append(row)
                changed = true
                continue
            }
            let previous = films[i]
            switch mode {
            case .insert: continue
            case .refresh(let source):
                guard previous.source == source else { continue }
                films[i].title = row.title
                films[i].series = row.series
                films[i].seriesID = row.seriesID
                films[i].episode = row.episode
                films[i].season = row.season
                films[i].year = row.year
                films[i].group = row.group
                films[i].remote = row.remote
                films[i].ext = row.ext
                films[i].commentURL = row.commentURL
                films[i].sidecar = row.sidecar
            case .playback:
                films[i].routes = row.routes
                films[i].action = row.action
            }
            if previous.externalPoster != true, let poster = row.poster { films[i].poster = poster }
            if previous.externalSummary != true, let info = row.summary, !info.isEmpty { films[i].summary = info }
            changed = true
        }
        guard changed else { throw Issue("没有可新增或更新的影片。") }
    }
}

final class Library: ObservableObject {
    static let folder = FileManager.default.urls(for: .applicationSupportDirectory,
        in: .userDomainMask)[0].appendingPathComponent("Ruins", isDirectory: true)
    private let file: URL
    private var writable = false
    @Published private var archive = Archive()
    @Published var error: String?
    var films: [Film] { archive.films }
    var servers: [Server] { archive.servers }
    func connect(_ server: Server, rows: [Film]) throws {
        try update {
            try $0.merge(rows, as: .refresh(server.key))
            $0.servers.append(server)
        }
    }

    init(directory: URL = Library.folder, seed: Bool = true) {
        file = directory.appendingPathComponent("archive.json")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: file.path) {
                archive = try JSONDecoder().decode(Archive.self, from: Data(contentsOf: file))
            }
            writable = true
            if seed && !archive.seeded && Bundle.main.url(forResource: "isle0", withExtension: "mp4") != nil {
                try addShorts()
            }
        } catch { self.error = "无法打开媒体库。\(error.localizedDescription)" }
    }

    private func update(_ mutate: (inout Archive) throws -> Void) throws {
        guard writable else { throw Issue("读取失败，已暂停写入以保护原数据。") }
        var draft = archive
        try mutate(&draft)
        try JSONEncoder().encode(draft).write(to: file, options: .atomic)
        archive = draft
    }

    private func report(_ work: () throws -> Void) {
        do { try work() } catch { self.error = error.localizedDescription }
    }

    func detach(_ server: Server) throws {
        try update {
            $0.films.removeAll { $0.source == server.key }
            $0.servers.removeAll { $0.id == server.id }
        }
        Vault.erase(server.key)
    }

    func addShorts() throws {
        let shorts = ["落日航线", "潮汐灯塔", "星环之下"].enumerated().map { i, title in
            Film(title: title, group: "Ruins 短片", address: "isle\(i)", duration: 20)
        }
        try update {
            try $0.merge(shorts, as: .insert)
            $0.seeded = true
        }
    }

    func sync(_ rows: [Film], from source: String) throws {
        try update { try $0.merge(rows, as: .refresh(source)) }
    }
    func keep(_ rows: [Film]) throws { try update { try $0.merge(rows, as: .playback) } }
    func add(_ rows: [Film]) throws { try update { try $0.merge(rows, as: .insert) } }
    func unsubscribe(_ source: String) throws {
        try update { state in
            for i in state.films.indices where state.films[i].source == source {
                state.films[i].source = nil
            }
        }
    }
    func change(_ id: UUID, _ edit: (inout Film) -> Void) {
        guard let index = films.firstIndex(where: { $0.id == id }) else { return }
        report { try update { edit(&$0.films[index]) } }
    }
    func remove(_ film: Film) {
        report {
            try update { $0.films.removeAll { $0.id == film.id } }
            if film.local, let url = film.url, url.deletingLastPathComponent().standardizedFileURL == Self.folder.standardizedFileURL {
                try FileManager.default.removeItem(at: url)
            }
        }
    }
    static func copyMovie(_ url: URL) throws -> Film {
        let name = UUID().uuidString + "." + url.pathExtension.lowercased()
        try FileManager.default.copyItem(at: url, to: folder.appendingPathComponent(name))
        return Film(title: url.deletingPathExtension().lastPathComponent, group: "本地视频", address: name, local: true)
    }
}
