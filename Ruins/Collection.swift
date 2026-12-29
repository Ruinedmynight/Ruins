import SwiftUI

extension Library {
    var history: [Film] {
        films.filter { $0.watched != nil }.sorted { ($0.watched ?? .distantPast) > ($1.watched ?? .distantPast) }
    }
    func matches(_ film: Film, _ query: String) -> Bool {
        query.isEmpty || [film.title, film.series ?? "", film.group, server(film)?.name ?? "", film.label]
            .contains { $0.localizedStandardContains(query) }
    }
}

struct Spotlight: View {
    @EnvironmentObject private var db: Library
    @EnvironmentObject private var box: BoxCatalog
    @EnvironmentObject private var nav: Navigation
    @State private var waiting = false
    @State private var art: URL?
    @State private var refreshID = 0
    @State private var index = 0

    @AppStorage("watch.hero") private var hero = true
    @AppStorage("watch.resume") private var resume = true
    @AppStorage("watch.saved") private var saved = true
    @AppStorage("watch.online") private var online = true
    @State private var editing = false

    private func shelf(_ title: String, _ rows: [Film]) -> some View {
        VStack(alignment:.leading, spacing:12) {
            Text(title).font(.title2.bold()).padding(.horizontal)
            ScrollView(.horizontal, showsIndicators:false) {
                LazyHStack(alignment:.top,spacing:14) {
                    ForEach(rows.prefix(12)) { row in FilmTile(film:row).frame(width:136) }
                }.padding(.horizontal)
            }
        }
    }
    private var picks: [Film] {
        var ids = Set<UUID>()
        let recent = db.history.filter { $0.position > 0 }
        let additions = Array(db.films.reversed())
        return Array((recent + additions).filter { ids.insert($0.id).inserted }.prefix(6))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                let items = picks
                if hero && !items.isEmpty {
                    TabView(selection: $index) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, film in
                            Feature(film: film).padding(.horizontal, 16).tag(i)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: items.count > 1 ? .always : .never))
                    .frame(height: 304)
                    .onChange(of: items.map(\.id)) { _ in index = 0 }
                }
                let ongoing = db.history.filter { $0.position > 0 }
                let favorites = db.films.filter(\.favorite)
                if resume && !ongoing.isEmpty { shelf("继续观看",ongoing) }
                if saved && !favorites.isEmpty { shelf("我的收藏",favorites) }
                if box.active.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("添加片源").font(.title2.bold())
                        SubscriptionEntry()
                        Button { nav.tab = 1 } label: {
                            Label("导入影片或连接媒体服务器", systemImage: "folder.badge.plus")
                        }
                    }.padding(.horizontal)
                } else if online {
                    if waiting { ProgressView("正在加载站点推荐").padding(.horizontal) }
                    OnlineRows(waiting: $waiting, retry: $refreshID, art: $art, titles: $nav.suggestions, play: nav.play)
                }
                if !box.active.isEmpty && !online && !(hero && !items.isEmpty) && !(resume && !ongoing.isEmpty) && !(saved && !favorites.isEmpty) {
                    Button("选择首页栏目") { editing = true }.padding()
                }
            }.padding(.vertical)
        }
        .navigationTitle("现在观看")
        .sheet(isPresented:$editing) {
            NavigationStack {
                Form {
                    Section("显示栏目") {
                        Toggle("精选轮播",isOn:$hero)
                        Toggle("继续观看",isOn:$resume)
                        Toggle("我的收藏",isOn:$saved)
                        Toggle("站点推荐",isOn:$online)
                    }
                    StationPicker()
                }.navigationTitle("编辑现在观看").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement:.confirmationAction) { Button("完成") { editing = false } } }
            }.presentationDetents([.medium,.large])
        }
        .toolbar {
            ToolbarItem(placement:.navigationBarTrailing) {
                Button { editing = true } label: { Label("编辑现在观看",systemImage:"square.and.pencil") }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button("刷新推荐") { online = true; refreshID += 1 }
                    StationPicker()
                } label: { Label("推荐站点", systemImage: "slider.horizontal.3") }
            }
        }
        .background(Aurora())
    }
}

struct Feature: View {
    @EnvironmentObject private var nav: Navigation
    let film: Film
    var body: some View {
        Cover(film: film)
            .overlay(LinearGradient(colors: [.clear, .black.opacity(0.92)], startPoint: .top, endPoint: .bottom))
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(film.position > 0 ? "继续观看   /   \(film.timeText)" : film.group)
                        .font(.caption.bold()).tracking(2).foregroundStyle(.orange)
                    Text(film.title).font(.system(.title, design: .serif, weight: .bold)).lineLimit(2)
                    HStack {
                        Button { nav.play(film) } label: {
                            Label(film.position > 0 ? "续播" : "播放", systemImage: "play.fill")
                        }.buttonStyle(.borderedProminent).tint(.orange).foregroundStyle(.black)
                        NavigationLink { FilmPage(id: film.id) } label: { Text("详情") }.buttonStyle(.bordered)
                    }
                }.foregroundStyle(.white).padding(22).padding(.bottom, 18)
            }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

struct FilmTile: View {
    @EnvironmentObject private var db: Library
    @EnvironmentObject private var nav: Navigation
    let film: Film
    var body: some View {
        NavigationLink { FilmPage(id: film.id) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear.aspectRatio(0.72, contentMode: .fit)
                    .overlay { Cover(film: film) }
                    .overlay(alignment: .topTrailing) {
                        if film.favorite { Image(systemName: "heart.fill").foregroundStyle(.orange).padding(9).shadow(radius: 3) }
                    }
                    .overlay(alignment: .bottom) {
                        if film.duration > 0 && film.position > 0 {
                            ProgressView(value: min(1, film.position / film.duration)).tint(.orange)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                Text(film.title).font(.subheadline.bold()).lineLimit(1)
                Text(db.server(film)?.name ?? film.group).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }.buttonStyle(.plain).contextMenu {
            Button("播放") { nav.play(film) }
            Button(film.favorite ? "取消收藏" : "收藏") { db.change(film.id) { $0.favorite.toggle() } }
        }
    }
}

struct CollectionView: View {
    @EnvironmentObject private var db: Library
    @EnvironmentObject private var nav: Navigation
    var source: String?
    var title = "媒体库"
    @State private var query = ""
    @State private var group = ""
    @State private var filter = 0
    @State private var alphabetical = false
    private var pool: [Film] { db.films.filter { source == nil || $0.source == source } }
    private var rows: [Film] {
        var seen = Set<String>()
        let ordered = filter == 3 ? db.history : Array(pool.reversed())
        let selected = ordered.filter { film in
            guard source == nil || film.source == source,
                  group.isEmpty || group == film.group, db.matches(film, query) else { return false }
            switch filter {
            case 1: return film.favorite
            case 2:
                guard let series = film.series else { return false }
                return seen.insert((film.source ?? "") + "|" + (film.seriesID ?? series)).inserted
            default: return true
            }
        }
        return alphabetical ? selected.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending } : selected
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Picker("显示", selection: $filter) {
                    Text("全部").tag(0)
                    Text("收藏").tag(1)
                    Text("剧集").tag(2)
                    Text("历史").tag(3)
                }.pickerStyle(.segmented)
                if filter == 3 { Almanac() }
                let visible = rows
                if visible.isEmpty { Text("没有符合条件的影片").foregroundStyle(.secondary).padding(.top, 44) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: 14)], spacing: 18) {
                    ForEach(visible) { FilmTile(film: $0) }
                }
            }.padding()
        }
        .navigationTitle(title)
        .searchable(text: $query, prompt: "影片、剧集或服务器")
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Menu {
                    Toggle("按名称排序", isOn: $alphabetical)
                    Picker("分类", selection: $group) {
                        Text("全部分类").tag("")
                        ForEach(Set(pool.map(\.group)).sorted(), id: \.self) { Text($0).tag($0) }
                    }
                } label: { Label("筛选", systemImage: group.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") }
                Menu { ImportActions() } label: { Label("添加", systemImage: "plus") }
            }
        }
    }
}

struct FilmPage: View {
    @EnvironmentObject private var db: Library
    @EnvironmentObject private var nav: Navigation
    @Environment(\.dismiss) private var dismiss
    @State private var removing = false
    let id: UUID
    var body: some View {
        if let film = db.films.first(where: { $0.id == id }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Cover(film: film).frame(height: 230).clipShape(RoundedRectangle(cornerRadius: 18))
                    Text(film.title).font(.title.bold())
                    Text([film.group, film.year.map(String.init), film.format.uppercased(), film.timeText]
                        .compactMap { $0 }.joined(separator: "  ·  ")).font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button { nav.play(film) } label: {
                            Label(film.position > 0 ? "继续观看" : "播放", systemImage: "play.fill").frame(maxWidth: .infinity)
                        }.buttonStyle(.borderedProminent)
                        if film.position > 0 {
                            Button("从头播放") { var copy = film; copy.position = 0; nav.play(copy) }.buttonStyle(.bordered)
                        }
                    }.controlSize(.large)
                    if let summary = film.summary { Text(summary).lineSpacing(5) }
                    MetadataPanel(film: film)
                    TrackEntry(film: film)
                    HStack {
                        Button("导入字幕") { nav.pick(.track(id, chat: false)) }
                        Button("导入弹幕") { nav.pick(.track(id, chat: true)) }
                    }.buttonStyle(.bordered)
                    if film.series != nil { Episodes(film: film, items: db.queue(for: film), play: nav.play) }
                    else {
                        ForEach(db.queue(for: film).filter { $0.id != id }.prefix(30)) { other in
                            Button { nav.play(other) } label: { Label(other.title, systemImage: "play.circle") }
                        }
                    }
                }.padding()
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button { db.change(id) { $0.favorite.toggle() } } label: {
                        Label("收藏", systemImage: film.favorite ? "heart.fill" : "heart")
                    }
                    Menu {
                        Button("清除进度") { db.change(id) { $0.watched = nil; $0.position = 0 } }
                        Button("清除字幕与弹幕") {
                            db.change(id) { $0.comments = []; $0.subtitles = []; $0.muteAutoChat = true; $0.muteAutoSub = true }
                        }
                        Button("移除影片", role: .destructive) { removing = true }
                    } label: { Label("更多", systemImage: "ellipsis.circle") }
                }
            }
            .confirmationDialog("将删除媒体库记录和应用内副本，保留原文件。", isPresented: $removing, titleVisibility: .visible) {
                Button("确认移除", role: .destructive) { db.remove(film); if db.error == nil { dismiss() } }
            }
        } else { Text("影片已移除") }
    }
}
