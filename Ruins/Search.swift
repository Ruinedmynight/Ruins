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
    private var criteria = [String:String]()
    private var pages = [String:Int]()
    private var errors = [String:String]()
    private var worker: Task<Void, Never>?
    private var seen = Set<String>()
    var canRetry: Bool { !running && !errors.isEmpty }

    struct Batch {
        let id: String
        var items = [BoxHit]()
        var problem: String?
    }

    func stop() {
        worker?.cancel()
        worker = nil
        running = false
        failures = errors.values.sorted()
        hasNext = pages.keys.contains { errors[$0] == nil }
    }

    func retry(_ sites:[BoxSite]) {
        run(term,sites,append:true,category:categoryID,filters:criteria,retryOnly:true)
    }

    func run(_ query: String, _ sites: [BoxSite], append: Bool = false, category: String? = nil, filters:[String:String] = [:], retryOnly:Bool = false) {
        stop()
        let same = query == term && categoryID == category && filters == criteria
        let continuing = append && same
        var replacing = !continuing && same && sites.count == 1 && !results.isEmpty && results.allSatisfy { $0.site.id == sites.first?.id }
        let eligible = sites.filter { query.isEmpty || $0.supportsSearch }
        if !continuing {
            pages.removeAll()
            errors.removeAll()
            if !replacing { results = []; seen.removeAll() }
            for site in eligible { pages[site.id] = 1 }
        }
        let targets = eligible.filter { pages[$0.id] != nil && retryOnly == (errors[$0.id] != nil) }
            .sorted { $0.priority < $1.priority }
        let requested = pages
        categoryID = category
        criteria = filters
        term = query
        count = targets.count
        progress = 0
        failures = errors.values.sorted()
        hasNext = false
        running = !targets.isEmpty
        worker = Task { [weak self] in
            await withTaskGroup(of: Batch.self) { group in
                var cursor = targets.makeIterator()
                func schedule(_ site: BoxSite) {
                    let next = requested[site.id] ?? 1
                    group.addTask {
                        do {
                            try Task.checkCancellation()
                            let rows: [BoxHit]
                            if let category { rows = try await site.category(category,page:next,filters:filters) }
                            else if query.isEmpty && next == 1 { rows = try await site.browse() }
                            else { rows = try await site.search(query,page:next) }
                            return Batch(id:site.id,items:rows)
                        } catch { return Batch(id:site.id,problem:site.name + " · " + error.localizedDescription) }
                    }
                }
                for _ in 0..<5 { if let site = cursor.next() { schedule(site) } }
                for await batch in group {
                    guard !Task.isCancelled, let self else { group.cancelAll(); return }
                    self.progress += 1
                    self.errors[batch.id] = batch.problem
                    if batch.problem == nil {
                        if replacing && !batch.items.isEmpty {
                            self.results = []
                            self.seen.removeAll()
                            replacing = false
                        }
                        let fresh = batch.items.filter { self.seen.insert($0.id).inserted }
                        if fresh.isEmpty { self.pages[batch.id] = nil }
                        else {
                            self.results.append(contentsOf:fresh)
                            self.pages[batch.id] = (requested[batch.id] ?? 1) + 1
                        }
                    }
                    if let site = cursor.next() { schedule(site) }
                }
            }
            guard !Task.isCancelled, let self else { return }
            self.failures = self.errors.values.sorted()
            if replacing && self.failures.isEmpty { self.failures = ["站点未返回新内容，已保留上次结果。"] }
            self.hasNext = self.pages.keys.contains { self.errors[$0] == nil }
            self.running = false
        }
    }
}

struct SearchScopePicker: View {
    @EnvironmentObject private var box: BoxCatalog
    @Binding var scope: String
    var includeLibrary = true
    var body: some View {
        let active = box.active.filter(\.supportsSearch)
        let ids = Set(active.map(\.id))
        Picker("搜索范围",selection:$scope) {
            Text(includeLibrary ? "全部可搜索站点和媒体库" : "全部可搜索站点").tag("")
            if includeLibrary { Text("仅媒体库").tag("local") }
            Section("按订阅") {
                ForEach(box.feeds.filter { $0.sites.contains(where:{ ids.contains($0.id) }) }) { feed in
                    Text(feed.name + " · " + String(feed.id.uuidString.prefix(4))).tag("feed:" + feed.id.uuidString)
                }
            }
            Section("按站点") {
                ForEach(active) { Text($0.name).tag($0.id) }
            }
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
    @AppStorage("query.exact") private var exact = false
    var sites: [BoxSite] { box.searchSites(scope) }
    var groups: [[BoxHit]] {
        var keys = [String]()
        var table = [String: [BoxHit]]()
        for hit in engine.results where !exact || hit.title.localizedCaseInsensitiveCompare(engine.term) == .orderedSame {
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
            SearchScopePicker(scope:$scope)
            Toggle("精确匹配片名",isOn:$exact)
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
        let visibleGroups = groups
        let local = (scope.isEmpty || scope == "local") ? db.films.filter { exact ? [$0.title,$0.series ?? ""].contains(where: { $0.localizedCaseInsensitiveCompare(engine.term) == .orderedSame }) : db.matches($0,engine.term) } : []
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
        if !visibleGroups.isEmpty || engine.hasNext {
            Section("在线结果") {
                if visibleGroups.isEmpty && !engine.running { Text("当前页没有匹配项，可继续加载。") }
                ForEach(visibleGroups, id: \.first?.id) { choices in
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
        if engine.canRetry { Button("仅重试失败站点") { engine.retry(sites) } }
        if !engine.failures.isEmpty {
            DisclosureGroup("未响应的站点 · \(engine.failures.count)") {
                ForEach(engine.failures.indices, id: \.self) { Text(engine.failures[$0]).font(.caption) }
            }
        }
    }
}
