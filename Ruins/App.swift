import SwiftUI
import UniformTypeIdentifiers

@main
struct RuinsApp: App {
    @StateObject private var library = Library()
    @StateObject private var catalog = BoxCatalog()
    @AppStorage("theme") private var theme = 0

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(library)
                .environmentObject(catalog)
                .preferredColorScheme(theme == 0 ? .dark : theme == 1 ? .light : nil)
                .tint(theme == 1 ? Color(red: 0.61, green: 0.24, blue: 0.07) : .orange)
                .task {
                    #if targetEnvironment(simulator) && DEBUG
                    if ProcessInfo.processInfo.environment["RUINS_LIVE"] == "1" {
                        await catalog.liveCheck()
                        return
                    }
                    #endif
                    if CatDevice.allowed { await CatUpdates.shared.check() }
                }
        }
    }
}

enum ImportJob {
    case videos, playlist, track(UUID, chat: Bool)
    var multiple: Bool { if case .videos = self { return true }; return false }

    func read(_ url: URL, siblings: [URL]) throws -> [Film] {
        switch self {
        case .videos:
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            var film = try Library.copyMovie(url)
            if let sidecar = LAN.select(url, siblings),
               let cues = try? Tracks.parse(Self.bytes(sidecar), chat: false) {
                film.subtitles = cues
            }
            return [film]
        case .playlist: return try Catalog.read(Self.bytes(url))
        case .track: return []
        }
    }

    static func bytes(_ url: URL) throws -> Data {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: 4_000_001) ?? Data()
        guard data.count <= 4_000_000 else { throw Issue("文件超过 4 MB。") }
        return data
    }
}

@MainActor final class Navigation: ObservableObject {
    @Published var tab = 0
    @Published var playing: Film?
    @Published var showURL = false
    @Published var showPicker = false
    @Published var working = false
    @Published var suggestions = [String]()
    var job = ImportJob.videos

    init() {
        #if targetEnvironment(simulator) && DEBUG
        tab = Int(ProcessInfo.processInfo.environment["RUINS_PREVIEW"] ?? "") ?? 0
        #endif
    }

    func play(_ film: Film) { playing = film }
    func pick(_ request: ImportJob) {
        job = request
        showPicker = true
    }

    func load(_ result: Result<[URL], Error>, into db: Library) async {
        working = true
        defer { working = false }
        let request = job
        do {
            let files = try result.get()
            guard let first = files.first else { return }
            if case let .track(id, chat) = request {
                let cues = try await Task.detached {
                    try Tracks.parse(ImportJob.bytes(first), chat: chat)
                }.value
                db.change(id) {
                    if chat { $0.comments = cues } else { $0.subtitles = cues }
                }
                return
            }
            let inputs = request.multiple ? files.filter { Film.formats.contains($0.pathExtension.lowercased()) } : [first]
            guard !inputs.isEmpty else { throw Issue("请选择视频文件，可同时选择同名字幕。") }
            var failures = [String]()
            for url in inputs {
                do {
                    let rows = try await Task.detached { try request.read(url, siblings: files) }.value
                    do { try db.add(rows) } catch {
                        for row in rows where row.local {
                            if let copy = row.url { try? FileManager.default.removeItem(at: copy) }
                        }
                        throw error
                    }
                } catch { failures.append(url.lastPathComponent + " · " + error.localizedDescription) }
            }
            if inputs.count > failures.count { tab = 2 }
            if !failures.isEmpty { db.error = failures.joined(separator: "\n") }
        } catch let e as CocoaError where e.code == .userCancelled { return }
        catch { db.error = error.localizedDescription }
    }
}

struct RootView: View {
    @StateObject private var nav = Navigation()
    @EnvironmentObject private var db: Library

    var body: some View {
        TabView(selection: $nav.tab) {
            NavigationStack { Spotlight() }.tabItem { Label("放映厅", systemImage: "play.rectangle.fill") }.tag(0)
            NavigationStack { Connections() }.tabItem { Label("片源", systemImage: "antenna.radiowaves.left.and.right") }.tag(1)
            NavigationStack { CollectionView() }.tabItem { Label("媒体库", systemImage: "rectangle.stack.fill") }.tag(2)
            NavigationStack { Lookup() }.tabItem { Label("搜索", systemImage: "magnifyingglass") }.tag(4)
            NavigationStack { Preferences() }.tabItem { Label("设置", systemImage: "gearshape") }.tag(3)
            #if targetEnvironment(simulator) && DEBUG
            if nav.tab == 5 { NavigationStack { CatPanel() }.tag(5) }
            #endif
        }
        .disabled(nav.working)
        .overlay {
            if nav.working { ProgressView("正在导入").padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18)) }
        }
        .sheet(isPresented: $nav.showURL) { LinkForm() }
        .fullScreenCover(item: $nav.playing) { Screening(start: $0) }
        .fileImporter(isPresented: $nav.showPicker, allowedContentTypes: [.data], allowsMultipleSelection: nav.job.multiple) { result in
            Task { await nav.load(result, into: db) }
        }
        .alert("Ruins", isPresented: Binding(get: { db.error != nil && nav.playing == nil },
                                            set: { if !$0 { db.error = nil } })) {
            Button("好") { db.error = nil }
        } message: { Text(db.error ?? "") }
        .environmentObject(nav)
    }
}
