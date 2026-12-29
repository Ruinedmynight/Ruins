import SwiftUI

@MainActor final class Aggregate: ObservableObject {
    @Published private(set) var results = [BoxHit]()
    @Published private(set) var failures = [String]()
    @Published private(set) var running = false
    @Published private(set) var progress = 0
    @Published private(set) var hasNext = false
    private(set) var term = ""
    private(set) var count = 0
    private var categoryID: String?
    private var page = 0
    private var worker: Task<Void, Never>?
    private var seen = Set<String>()

    struct Batch {
        var items = [BoxHit]()
        var problem: String?
    }

    func stop() {
        worker?.cancel()
        worker = nil
        running = false
    }

    func run(_ query: String, _ sites: [BoxSite], append: Bool = false, category: String? = nil) {
        stop()
        if categoryID != category { results = []; seen.removeAll(); page = 0 }
        categoryID = category
        var replacing = !append && query == term && sites.count == 1 && !results.isEmpty && results.allSatisfy { $0.site.id == sites.first?.id }
        if replacing { page = 0 }
        else if !append || query != term {
            results = []
            seen.removeAll()
            page = 0
        }
        term = query
        count = sites.count
        progress = 0
        failures = []
        hasNext = false
        running = !sites.isEmpty
        let next = page + 1
        let targets = sites.sorted { $0.priority < $1.priority }
        worker = Task { [weak self] in
            await withTaskGroup(of: Batch.self) { group in
                var cursor = targets.makeIterator()
                func schedule(_ site: BoxSite) {
                    group.addTask {
                        do {
                            try Task.checkCancellation()
                            if let category { return Batch(items: try await site.category(category,page:next)) }
                            if query.isEmpty && next == 1 { return Batch(items: try await site.browse()) }
                            return Batch(items: try await site.search(query, page: next))
                        } catch { return Batch(problem: site.name + " · " + error.localizedDescription) }
                    }
                }
                for _ in 0..<5 { if let site = cursor.next() { schedule(site) } }
                for await batch in group {
                    guard !Task.isCancelled, let self else { group.cancelAll(); return }
                    self.progress += 1
                    if let error = batch.problem { self.failures.append(error) }
                    if replacing && !batch.items.isEmpty {
                        self.results = []
                        self.seen.removeAll()
                        replacing = false
                    }
                    let fresh = batch.items.filter { self.seen.insert($0.id).inserted }
                    if !fresh.isEmpty {
                        self.results.append(contentsOf: fresh)
                        self.hasNext = true
                    }
                    if let site = cursor.next() { schedule(site) }
                }
            }
            guard !Task.isCancelled else { return }
            if replacing && self?.failures.isEmpty == true { self?.failures = ["站点未返回新内容，已保留上次结果。"] }
            self?.page = next
            self?.running = false
        }
    }
}

struct Lookup: View {
    @EnvironmentObject private var db: Library
    @EnvironmentObject private var box: BoxCatalog
    @EnvironmentObject private var nav: Navigation
    @StateObject private var engine = Aggregate()
    @State private var input = ""
    @State private var scope = ""
    @State private var submitted = false
    @AppStorage("query.store") private var remember = true
    @AppStorage("query.history") private var log = Data()
    var recent: [String] { (try? JSONDecoder().decode([String].self, from: log)) ?? [] }
    var sites: [BoxSite] { box.active.filter { !$0.utility && (scope.isEmpty || scope == $0.id) } }
    var groups: [[BoxHit]] {
        var keys = [String]()
        var table = [String: [BoxHit]]()
        for hit in engine.results {
            if table[hit.grouping] == nil { keys.append(hit.grouping) }
            table[hit.grouping, default: []].append(hit)
        }
        return keys.compactMap { table[$0] }
    }

    func save(_ terms: [String]) { log = (try? JSONEncoder().encode(Array(terms.prefix(12)))) ?? Data() }
    func submit(_ term: String) {
        let query = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        input = query
        if remember && query.count <= 100 { save([query] + recent.filter { $0 != query }) }
        submitted = true
        engine.run(query, sites)
    }

    var body: some View {
        List {
            Picker("搜索范围", selection: $scope) {
                Text("全部内容站和媒体库").tag("")
                Text("仅媒体库").tag("local")
                ForEach(box.active.filter { !$0.utility }) { Text($0.name).tag($0.id) }
            }
            if submitted {
                hits
            } else {
                if remember && !recent.isEmpty {
                    Section("最近搜索") {
                        ForEach(recent, id: \.self) { term in Button(term) { submit(term) } }
                            .onDelete { indices in var terms = recent; terms.remove(atOffsets: indices); save(terms) }
                    }
                }
                if !nav.suggestions.isEmpty {
                    Section("站点推荐") {
                        ForEach(Array(nav.suggestions.prefix(8).enumerated()), id: \.offset) { _, term in
                            Button(term) { submit(term) }
                        }
                    }
                }
                Text("提交搜索会将关键词发送到所选的已启用内容站。").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("搜索")
        .searchable(text: $input, prompt: "输入片名或剧名")
        .onSubmit(of: .search) { submit(input) }
        .onChange(of: scope) { _ in engine.stop(); submitted = false }
        .onChange(of: input) { if $0 != engine.term { engine.stop(); submitted = false } }
        .onChange(of: sites.map(\.id)) { _ in engine.stop(); submitted = false }
        .onChange(of: remember) { if !$0 { save([]) } }
        .onDisappear { engine.stop() }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Toggle("保留搜索记录", isOn: $remember)
                    Button("清空记录", role: .destructive) { save([]) }
                } label: { Label("记录设置", systemImage: "ellipsis.circle") }
            }
        }
    }

    @ViewBuilder private var hits: some View {
        let local = (scope.isEmpty || scope == "local") ? db.films.filter { db.matches($0, engine.term) } : []
        if engine.running {
            HStack {
                ProgressView(value: Double(engine.progress), total: Double(max(engine.count, 1)))
                Button("停止") { engine.stop() }
            }
        }
        if !local.isEmpty {
            Section("媒体库") {
                ForEach(local) { film in
                    NavigationLink(film.title) { FilmPage(id: film.id) }
                }
            }
        }
        if !engine.results.isEmpty {
            Section("在线结果") {
                ForEach(groups, id: \.first?.id) { choices in
                    if let film = choices.first {
                        NavigationLink { BoxDetail(matches: choices, play: nav.play) } label: {
                            HStack(spacing: 14) {
                                ArtTile(url: film.poster).frame(width: 62, height: 86).cornerRadius(8)
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(film.title).font(.headline)
                                    Text("\(film.year)  \(film.note)").font(.caption).foregroundStyle(.secondary)
                                    Text(choices.count > 1 ? "\(choices.count) 个来源" : film.site.name).font(.caption.bold()).foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                }
                if !engine.running && engine.hasNext {
                    Button("加载更多") { engine.run(engine.term, sites, append: true) }
                }
            }
        } else if !engine.running && local.isEmpty { Text("没有找到相关影片") }
        if !engine.failures.isEmpty {
            DisclosureGroup("未响应的站点 · \(engine.failures.count)") {
                ForEach(engine.failures.indices, id: \.self) { Text(engine.failures[$0]).font(.caption) }
            }
        }
    }
}
