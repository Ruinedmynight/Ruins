import SwiftUI
import AVKit

final class PlaybackClock:ObservableObject {
    var value=0.0 {didSet{repeatSegment()}}
    var duration=0.0
    var jump:((Double)->Void)?
    var pauseForSource: (() -> (() -> Void)?)?
    @Published var requestedStep = 0
    func episode(_ step:Int) { requestedStep = step }
    @Published var failed=false
    @Published var pointA:Double?
    @Published var pointB:Double?
    private var seeking=false
    func clearLoop(){pointB=nil;pointA=nil;seeking=false}
    func repeatSegment(){
        guard let a=pointA,let b=pointB,b>a,let jump,!failed else {return}
        if value<b {seeking=false;return}
        if !seeking {seeking=true;jump(a)}
    }
}

struct Cinema: UIViewControllerRepresentable {
    @AppStorage("player.frame") private var framing = "fit"
    private var gravity: AVLayerVideoGravity {
        switch framing {
        case "fill": return .resizeAspectFill
        case "stretch": return .resize
        default: return .resizeAspect
        }
    }
    @EnvironmentObject var position:PlaybackClock
    let film: Film
    let speed: Float
    let showChat: Bool
    let library: Library
    @Environment(\.dismiss) private var dismiss

    let captions:Bool
    let delay:Double
    let ended:(UUID)->Void
    init(film: Film, speed: Float, showChat: Bool, library: Library, captions:Bool, delay:Double, ended:@escaping (UUID)->Void) {
        self.captions=captions; self.delay=delay; self.ended=ended
        self.film = film
        self.speed = speed
        self.showChat = showChat
        self.library = library
    }

    func makeCoordinator() -> Session { Session(film, library, showChat) }
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.videoGravity = gravity
        vc.allowsPictureInPicturePlayback = true
        vc.canStartPictureInPictureAutomaticallyFromInline = true
        let session = context.coordinator
        session.position=position
        position.pauseForSource = { [weak session] in
            guard let session, session.active, session.player.rate > 0 else { return nil }
            session.player.pause()
            return { [weak session] in
                guard let session, session.active else { return }
                session.player.play()
            }
        }
        position.jump={ [weak session] seconds in
            session?.player.seek(to:CMTime(seconds:seconds,preferredTimescale:600))
        }
        session.close = { dismiss() }
        session.ended=ended; session.captions=captions; session.delay=delay
        session.start(vc, speed)
        return vc
    }
    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {
        let s=context.coordinator
        if vc.videoGravity != gravity { vc.videoGravity = gravity }
        s.film=film
        if s.rate != speed {s.rate=speed;s.player.defaultRate=speed;if s.player.rate>0 && !s.boosting {s.player.rate=speed}}
        s.captions=captions; s.chat=showChat; s.delay=delay; s.ended=ended
        s.tick(s.player.currentTime().seconds)
    }
    static func dismantleUIViewController(_ vc: AVPlayerViewController, coordinator: Session) {
        coordinator.stop()
        vc.player = nil
    }
}

final class Session {
    var film: Film
    var rate:Float=1
    var boosting = false
    let tracks=max(1,min(6,UserDefaults.standard.object(forKey:"density") as? Int ?? 4))
    let alpha=UserDefaults.standard.object(forKey:"opacityChat") as? Double ?? 0.88
    let db: Library
    var chat: Bool
    var captions=true
    var delay=0.0
    var ended:((UUID)->Void)?
    let player = AVPlayer()
    weak var position:PlaybackClock?
    var loader:RangeLoader?
    let gestures=TouchControl()
    let caption = UILabel()
    var lanes = [UILabel]()
    weak var overlay: UIView?
    var timer: Any?
    var end: NSObjectProtocol?
    var interrupted:NSObjectProtocol?
    var status: NSKeyValueObservation?
    var close: (() -> Void)?
    var lastSave = Date()
    var complete = false
    var active = true
    init(_ film: Film, _ db: Library, _ chat: Bool) {
        self.film = film
        self.db = db
        self.chat = chat
    }
    func start(_ vc: AVPlayerViewController, _ speed: Float) {
        guard let url = film.url else { failed(); return }
        let item:AVPlayerItem
        if let server=db.server(film) {
            let adapter=RangeLoader(server,url,film.format);loader=adapter
            item=AVPlayerItem(asset:adapter.asset())
        } else {item=AVPlayerItem(url:url)}
        gestures.attach(vc.view)
        gestures.boost = { [weak self] active in
            guard let self, self.active, self.boosting != active else { return false }
            if active && (self.player.rate <= 0 || self.player.rate >= 2) { return false }
            self.boosting = active
            if self.player.rate > 0 { self.player.rate = active ? 2 : self.rate }
            return true
        }
        gestures.episode = { [weak self] step in self?.position?.episode(step) }
        gestures.jump={ [weak self] seconds in
            guard let p=self?.player,let length=p.currentItem?.duration.seconds,length.isFinite,p.currentTime().seconds.isFinite else {return}
            p.seek(to:CMTime(seconds:min(length,max(0,p.currentTime().seconds+seconds)),preferredTimescale:600))
        }
        gestures.toggle={ [weak player] in if player?.rate==0 {player?.play()} else {player?.pause()} }
        player.replaceCurrentItem(with: item)
        vc.player = player
        if let view = vc.contentOverlayView {
            overlay = view
            caption.textAlignment = .center
            caption.textColor = .white
            caption.font = .boldSystemFont(ofSize: CGFloat(UserDefaults.standard.object(forKey:"subtitleSize") as? Double ?? 19))
            caption.numberOfLines = 3
            caption.shadowColor = .black
            caption.shadowOffset = CGSize(width: 1, height: 1)
            view.addSubview(caption)
            for _ in 0..<tracks {
                let label = UILabel()
                label.font = .boldSystemFont(ofSize: 17)
                label.textColor = .white;label.alpha=alpha
                label.shadowColor = .black
                label.shadowOffset = CGSize(width: 1, height: 1)
                view.addSubview(label)
                lanes.append(label)
            }
        }
        status = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            if item.status == .failed { DispatchQueue.main.async { self?.failed() } }
        }
        interrupted=NotificationCenter.default.addObserver(forName:.AVPlayerItemFailedToPlayToEndTime,object:item,queue:.main){ [weak self] _ in self?.failed() }
        end = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            self?.complete = true
            self?.save()
            if let self, self.active { self.ended?(self.film.id) }
        }
        timer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            self?.tick(time.seconds)
        }
        if film.position > 0 { player.seek(to: CMTime(seconds: film.position, preferredTimescale: 600)) }
        rate=speed
        player.defaultRate = speed
        player.play()
    }
    func failed() {
        guard active else { return }
        if let position {position.failed=true} else {close?()}
    }
    func save() {
        let seconds = player.currentTime().seconds
        let duration = player.currentItem?.duration.seconds ?? 0
        guard seconds.isFinite, seconds > 0, player.currentItem?.status == .readyToPlay else { return }
        db.change(film.id) {
            $0.watched = Date()
            $0.duration = duration.isFinite && duration > 0 ? duration : 0
            $0.position = complete || $0.duration == 0 ? 0 : seconds
        }
        lastSave = Date()
    }
    func tick(_ t: Double) {
        guard active, t.isFinite else { return }
        if t>=0 {position?.value=t}
        if let d=player.currentItem?.duration.seconds,d.isFinite {position?.duration=d}
        if player.rate > 0 { complete = false }
        if Date().timeIntervalSince(lastSave) > 10 { save() }
        guard let bounds = overlay?.bounds else { return }
        caption.frame = CGRect(x: 10, y: bounds.height * 0.73, width: max(0, bounds.width-20), height: 78)
        caption.text = captions ? film.subtitles.last { $0.start <= t-delay && t-delay < $0.end }?.text : nil
        lanes.forEach { $0.isHidden = true }
        guard chat, !film.comments.isEmpty, lanes.count == tracks else { return }
        let commentTime = t - (film.commentDelay ?? 0)
        var low = 0, high = film.comments.count
        while low < high {
            let mid = (low + high) / 2
            if film.comments[mid].start <= commentTime { low = mid + 1 } else { high = mid }
        }

        for i in max(0,low-tracks)..<low {
            let cue = film.comments[i]
            guard commentTime < cue.end else { continue }
            let label = lanes[i % tracks]
            label.isHidden = false
            if label.text != cue.text { label.text = cue.text; label.sizeToFit() }
            let x = bounds.width - CGFloat((commentTime-cue.start)/6) * (bounds.width + label.bounds.width)
            label.frame.origin = CGPoint(x: x, y: CGFloat(62 + (i % tracks)*24))
        }
    }
    func stop() {
        active = false
        loader?.stop()
        player.pause()
        if let timer { player.removeTimeObserver(timer) }
        if let end { NotificationCenter.default.removeObserver(end) }
        if let interrupted {NotificationCenter.default.removeObserver(interrupted)}
        status?.invalidate()
        save()
        ended = nil
        close = nil
    }
}

struct Screening: View {
    let start:Film
    @EnvironmentObject var db:Library
    @Environment(\.dismiss) private var dismiss
    @AppStorage("autoNext") var autoNext=false
    @AppStorage("speed") var speed=1.0
    @AppStorage("chat") var chat=true
    @State private var captions=true
    @State private var current:Film?
    @State private var timingFilm: Film?
    @State private var queue=false
    @State private var queueQuery=""
    @State private var locked=false
    @State private var descending=false
    @State private var seasonFilter: Int?
    @AppStorage("player.compactQueue") private var compactQueue = true
    @AppStorage("player.thinProgress") private var thinProgress = true
    private var seasons: [Int] { Set(items.compactMap(\.season)).sorted() }
    var playlist:[Film] {
        let list = items.filter { (seasonFilter == nil || $0.season == seasonFilter) && $0.matchesEpisode(queueQuery) }
        return descending ? Array(list.reversed()):list
    }
    @AppStorage("autoTracks") var autoTracks=true
    @AppStorage("onlineChat") var onlineChat=true
    @EnvironmentObject var box:BoxCatalog
    @StateObject var clock=PlaybackClock()
    @State private var lastClock=0.0
    @State private var lastSample=Date()
    @State var resolved:URL?
    @State var phase=""
    @State var reason=""
    @State var pageLinks=[URL]()
    @State var qualityNames=[URL:String]()
    @State private var stopAfterEpisode = false
    @AppStorage("outroSeconds") var outroSeconds = 0
    @AppStorage("player.swipeEpisodes") private var swipeEpisodes = false
    @State var streamHeaders=[String:String]()
    @AppStorage("introSeconds") var introSeconds=0
    @State var hiddenPrompt=false
    var activeAction:MediaAction? {if let route {return route.action};return (current ?? start).action}
    var selectedAddress:String {route?.url.absoluteString ?? (current ?? start).address}
    @State private var route:PlayLink?
    @State private var revision=0
    @AppStorage("tryRoutes") private var tryRoutes=false
    @State private var attempted=Set<String>()
    @State private var renewed = Set<String>()
    @AppStorage("player.renew") private var renew = true
    @State private var stopAt:Date?
    @State var tracksPanel=false
    @State var immersive=false
    var film:Film {
        var value=current ?? start
        if let route {value.address=route.url.absoluteString;value.ext=route.url.pathExtension}
        if let resolved {value.address=resolved.absoluteString;value.ext=resolved.pathExtension}
        if let row=db.films.first(where:{$0.id==value.id}) {value.comments=row.comments;value.subtitles=row.subtitles;value.muteAutoSub=row.muteAutoSub;value.muteAutoChat=row.muteAutoChat
            value.subtitleDelay = row.subtitleDelay
            value.commentDelay = row.commentDelay
        }
        return value
    }
    @State private var sourceOrigin: Film?
    @State private var resumeAfterSearch: (() -> Void)?
    var items:[Film] { db.queue(for:current ?? start) }
    private func showSources() {
        var snapshot = current ?? start
        if clock.value.isFinite && clock.value > 0 { snapshot.position = clock.value }
        resumeAfterSearch = clock.pauseForSource?()
        sourceOrigin = snapshot
    }
    private func useSource(_ row: Film) {
        guard sourceOrigin?.id == film.id else { sourceOrigin = nil; return }
        resumeAfterSearch = nil
        sourceOrigin = nil
        switchTo(row,preferLine:false)
    }
    private var sourceButton: some View {
        Button { showSources() } label: { Label("搜索其他片源",systemImage:"magnifyingglass") }
    }
    @AppStorage("playerMode") var mode=0
    @AppStorage("player.frame") private var framing = "fit"
    private var frameMenu: some View {
        let common = ["fit","fill","stretch"]
        let value = Binding<String>(get:{ compatibility || common.contains(framing) ? framing : "fit" },set:{ framing = $0 })
        return Menu {
            Picker("画面尺寸",selection:value) {
                Text("适应屏幕").tag("fit")
                Text("填满并裁切").tag("fill")
                Text("拉伸铺满").tag("stretch")
                if compatibility {
                    ForEach(["4:3","5:4","16:9","16:10","18:9","21:9"],id:\.self) { ratio in
                        Text(ratio).tag(ratio)
                    }
                }
            }
        } label: { Label("画面尺寸",systemImage:"aspectratio") }
    }
    var compatibility:Bool {mode==2 || (mode==0 && (film.useMPV || !streamHeaders.isEmpty || (resolved.map{CatDevice.local($0) && $0.path.contains("/proxy")} ?? false)))}
    func adjacent(_ n:Int)->Film? {
        guard let i=items.firstIndex(where:{$0.id==film.id}),items.indices.contains(i+n) else { return nil }
        return items[i+n]
    }

    private var sessionKey: String { film.id.uuidString + selectedAddress + String(revision) }

    private func switchTo(_ item: Film, line: PlayLink? = nil, resume: Bool = false, preferLine: Bool = true) {
        var next = item
        if resume {
            if clock.value.isFinite && clock.value > 0 { next.position = clock.value }
        } else {
            attempted.removeAll()
            renewed.removeAll()
            clock.clearLoop()
            clock.duration = 0
            clock.value = 0
            hiddenPrompt = false
        }
        current = next
        if !resume, preferLine, let previous = route, let matches = item.routes?.filter({ $0.name == previous.name }), matches.count == 1 {
            route = matches.first
        } else { route = line }
        revision += 1
        resolved = nil
        streamHeaders.removeAll()
        pageLinks.removeAll()
        qualityNames.removeAll()
        reason = ""
        clock.failed = false
    }

    private func choose(_ url: URL) {
        var copy = current ?? start
        if clock.value.isFinite && clock.value > 0 { copy.position = clock.value }
        current = copy
        resolved = url
        clock.failed = false
    }

    private func recover() {
        locked = false
        if renew, resolved != nil, activeAction != nil, clock.value.isFinite, clock.value > 5,
           !renewed.contains(selectedAddress) {
            renewed.insert(selectedAddress)
            switchTo(current ?? start,line:route,resume:true)
            return
        }
        guard tryRoutes, attempted.count < 3 else { return }
        if let url = resolved, let i = pageLinks.firstIndex(of: url), pageLinks.indices.contains(i + 1) {
            attempted.insert(url.absoluteString)
            choose(pageLinks[i + 1])
            return
        }
        attempted.insert(selectedAddress)
        if let other = film.routes?.first(where: { !attempted.contains($0.id) }) {
            switchTo(current ?? start, line: other, resume: true)
        }
    }

    private var qualityMenu: some View {
        Menu("画质") {
            ForEach(pageLinks.indices, id:\.self) { i in
                let url = pageLinks[i]
                let name = qualityNames[url] ?? ""
                let fallback = "视频 \(i+1)" + (url.pathExtension.isEmpty ? "" : " · " + url.pathExtension.uppercased())
                Button { attempted.removeAll(); choose(url) } label: {
                    Label(name.isEmpty ? fallback : name,systemImage:resolved == url ? "checkmark" : "play")
                }
            }
        }
    }

    private var options: some View {
        Menu {
            sourceButton
            frameMenu
            if pageLinks.count > 1 { qualityMenu }
            Picker("播放内核", selection: $mode) {
                Text("自动").tag(0)
                Text("系统").tag(1)
                Text("mpv").tag(2)
            }
            Toggle("自动连播", isOn: $autoNext)
            Toggle("自动换线", isOn: $tryRoutes)
            Toggle("中断后刷新播放地址",isOn:$renew)
            SegmentActions(clock: clock)
            Picker("跳过片头", selection: $introSeconds) {
                Text("关闭").tag(0)
                ForEach([30, 60, 90, 120], id: \.self) { Text("\($0) 秒").tag($0) }
            }
            Picker("片尾跳过按钮",selection:$outroSeconds) {
                Text("关闭").tag(0)
                ForEach([30,60,90,120,180],id:\.self) { Text("\($0) 秒").tag($0) }
            }
            Toggle("上下滑动切集",isOn:$swipeEpisodes)
            Menu("定时停止") {
                Button(stopAfterEpisode ? "取消本集播完停止" : "本集播完停止") {
                    stopAt = nil
                    stopAfterEpisode.toggle()
                }
                ForEach([15, 30, 45, 60], id: \.self) { minutes in
                    Button("\(minutes) 分钟") { stopAfterEpisode = false; stopAt = Date().addingTimeInterval(Double(minutes * 60)) }
                }
                Button("取消定时") { stopAt = nil; stopAfterEpisode = false }
            }
            Menu("字幕与弹幕") {
                Toggle("显示弹幕", isOn: $chat)
                Toggle("显示外挂字幕", isOn: $captions)
                Button("分别调整字幕和弹幕时间") { timingFilm = film }
            }
        } label: { Label("更多", systemImage: stopAt == nil && !stopAfterEpisode ? "ellipsis.circle" : "moon.zzz") }
    }

    @ViewBuilder private var lines: some View {
        if let choices = film.routes, choices.count > 1 {
            Menu {
                sourceButton
                ForEach(choices) { link in
                    Button { attempted.removeAll(); switchTo(current ?? start, line: link, resume: true) } label: {
                        Label(link.name, systemImage: link.id == selectedAddress ? "checkmark" : "play")
                    }
                }
            } label: { Label("切换线路", systemImage: "arrow.triangle.swap") }
        }
    }

    private var header: some View {
        HStack(spacing: 18) {
            Button { dismiss() } label: { Label("关闭", systemImage: "chevron.down") }
            VStack(alignment: .leading, spacing: 2) {
                Text(film.title).font(.headline).lineLimit(1)
                Text((compatibility ? "mpv" : "AVPlayer") + "   /   " + (film.episode == nil ? film.format.uppercased() : film.label))
                    .font(.caption.monospacedDigit()).foregroundStyle(.orange).lineLimit(1)
            }
            Spacer(minLength: 0)
            let liked = db.films.first { $0.id == film.id }?.favorite == true
            Button { db.change(film.id) { $0.favorite.toggle() } } label: {
                Label("收藏", systemImage: liked ? "heart.fill" : "heart")
            }
            lines
            options
        }.labelStyle(.iconOnly).padding(.horizontal).frame(minHeight: 52)
    }

    private var controls: some View {
        HStack {
            Button { if let row = adjacent(-1) { switchTo(row) } } label: {
                Label("上一集", systemImage: "backward.end.fill")
            }.disabled(adjacent(-1) == nil)
            Spacer()
            Menu {
                Picker("倍速", selection: $speed) {
                    ForEach([0.5, 0.75, 1, 1.25, 1.5, 1.75, 2], id: \.self) { rate in
                        Text("\(rate, specifier: "%g")×").tag(rate)
                    }
                }
            } label: { Text("\(speed, specifier: "%g")×").font(.headline.monospacedDigit()) }
            Spacer()
            Button { tracksPanel = true } label: { Label("字幕与弹幕", systemImage: "captions.bubble") }
            Spacer()
            Button { seasonFilter = seasons.count > 1 ? film.season : nil; queue = true } label: { Label("播放列表", systemImage: "list.bullet") }
            Spacer()
            Button { immersive = true } label: { Label("沉浸模式", systemImage: "arrow.up.left.and.arrow.down.right") }
            Spacer()
            Button { if let row = adjacent(1) { switchTo(row) } } label: {
                Label("下一集", systemImage: "forward.end.fill")
            }.disabled(adjacent(1) == nil)
        }.labelStyle(.iconOnly).font(.title3).padding(.horizontal, 22).frame(height: 52)
    }

    @ViewBuilder private var surface: some View {
        let id = film.id
        if activeAction != nil && resolved == nil {
            ResolvingCard(film: film, message: phase)
        } else if compatibility {
            CompatibleScreen(film: film, headers: streamHeaders, speed: Float(speed), captions: captions, delay: film.subtitleDelay ?? 0, chat: chat) {
                advance(id)
            }
        } else {
            Cinema(film: film, speed: Float(speed), showChat: chat, library: db, captions: captions, delay: film.subtitleDelay ?? 0, ended: advance)
        }
    }

    private func advance(_ id: UUID) {
        guard id == film.id, sourceOrigin == nil else { return }
        if stopAfterEpisode { dismiss(); return }
        if autoNext, let next = adjacent(1) { switchTo(next) }
    }

    private var stage: some View {
        ZStack {
            surface.id(sessionKey + film.address)
            if clock.failed {
                VStack(spacing: 14) {
                    Text("无法播放").font(.headline)
                    Text(reason).font(.footnote).lineLimit(3)
                    HStack {
                        Button("重试") { attempted.removeAll(); switchTo(current ?? start, line: route, resume: true) }
                        lines
                        Button(compatibility ? "用系统播放" : "用 mpv 播放") { mode = compatibility ? 1 : 2 }
                    }.buttonStyle(.bordered)
                    sourceButton.buttonStyle(.borderedProminent).tint(.orange)
                }.padding().frame(maxWidth: .infinity, maxHeight: .infinity).background(.black)
            } else if clock.pointB == nil && !hiddenPrompt && (activeAction == nil || resolved != nil) {
                EpisodePrompt(clock: clock, intro: introSeconds, outro: outroSeconds, auto: autoNext, next: stopAfterEpisode ? nil : adjacent(1),
                              hide: { hiddenPrompt = true }, play: { switchTo($0) })
            }
            if immersive && locked { Color.black.opacity(0.001).contentShape(Rectangle()).onTapGesture {} }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment:.bottom) {
            if immersive && thinProgress && !clock.failed {
                TimelineView(.periodic(from:.now,by:0.5)) { _ in
                    if clock.duration.isFinite && clock.duration > 0 && clock.value.isFinite {
                        GeometryReader { geo in
                            Color.orange.frame(width:geo.size.width * CGFloat(min(1,max(0,clock.value / clock.duration))))
                        }.frame(height:2).background(.white.opacity(0.22))
                    }
                }.allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topTrailing) {
            if immersive {
                HStack {
                    Button { locked.toggle() } label: { Label("锁定触控", systemImage: locked ? "lock.fill" : "lock.open") }
                    if !locked { frameMenu; lines; Button { immersive = false } label: { Label("还原", systemImage: "arrow.down.right.and.arrow.up.left") } }
                }.labelStyle(.iconOnly).padding().background(.ultraThinMaterial, in: Capsule()).padding(8)
            }
        }
    }

    private func selectEpisode(_ row: Film) {
        if row.id != film.id { switchTo(row) }
        queue = false
    }

    private func episodeButton(_ row: Film, compact: Bool) -> some View {
        let current = row.id == film.id
        return Button { selectEpisode(row) } label: {
            VStack(spacing: 6) {
                if compact {
                    Text(seasonFilter == nil && row.season != nil ? row.label : String(row.episode ?? 0))
                        .font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.65)
                        .frame(maxWidth:.infinity,minHeight:34)
                } else {
                    HStack {
                        Cover(film:row).frame(width:78,height:48).cornerRadius(7)
                        VStack(alignment:.leading,spacing:4) {
                            if row.episode != nil { Text(row.label).font(.caption.bold()).foregroundStyle(.secondary) }
                            Text(row.title).lineLimit(2)
                        }
                        Spacer()
                        if current { Image(systemName:"speaker.wave.2.fill") }
                    }
                }
                if row.duration > 0 {
                    ProgressView(value:min(1,max(0,row.position / row.duration))).tint(.orange)
                } else if compact { Color.clear.frame(height:4) }
            }
            .padding(8)
            .foregroundStyle(current ? Color.orange : Color.primary)
            .background(current ? Color.orange.opacity(0.18) : Color.primary.opacity(0.07),in:RoundedRectangle(cornerRadius:12))
        }.buttonStyle(.plain).id(row.id)
        .accessibilityLabel((current ? "正在播放 " : "") + row.label + " " + row.title)
    }

    private var queueSheet: some View {
        let rows = playlist
        let numbered = !items.isEmpty && items.allSatisfy { $0.episode != nil }
        let compact = compactQueue && numbered
        return NavigationStack {
            ScrollViewReader { proxy in
                VStack(spacing:12) {
                    HStack {
                        if seasons.count > 1 {
                            Picker("选季",selection:$seasonFilter) {
                                Text("全部剧集").tag(nil as Int?)
                                ForEach(seasons,id:\.self) { n in Text("第 \(n) 季").tag(Optional(n)) }
                            }
                        }
                        Spacer()
                        if numbered {
                            Button { compactQueue.toggle() } label: {
                                Label("切换选集布局",systemImage:compact ? "list.bullet" : "square.grid.2x2")
                            }.labelStyle(.iconOnly)
                        }
                        Button("定位当前") {
                            seasonFilter = seasons.count > 1 ? film.season : nil
                            queueQuery = ""
                            Task { @MainActor in
                                await Task.yield()
                                withAnimation { proxy.scrollTo(film.id,anchor:.center) }
                            }
                        }
                    }.padding(.horizontal)
                    ScrollView {
                        if rows.isEmpty { Text("没有匹配的剧集").foregroundStyle(.secondary).padding() }
                        LazyVGrid(columns:[GridItem(compact ? .adaptive(minimum:66,maximum:120) : .flexible())],spacing:10) {
                            ForEach(rows) { row in episodeButton(row,compact:compact) }
                        }.padding(.horizontal)
                    }
                    .onAppear { proxy.scrollTo(film.id,anchor:.center) }
                }
            }
            .searchable(text:$queueQuery,prompt:"输入集数或标题")
            .navigationTitle("播放列表 · \(rows.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.navigationBarLeading) { Button(descending ? "倒序" : "正序") { descending.toggle() } }
                ToolbarItem(placement:.confirmationAction) { Button("完成") { queue = false } }
            }
        }.presentationDetents([.medium,.large]).onDisappear { queueQuery = "" }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !immersive { header }
            stage
            if !immersive {
                if let a = clock.pointA { SegmentStatus(a: a, b: clock.pointB, reset: clock.clearLoop) }
                if !clock.failed && (activeAction == nil || resolved != nil) {
                    SeekPanel(filmID: film.id, clock: clock).id(film.id)
                }
                controls
            }
        }
        .background(Color.black.ignoresSafeArea())
        .environmentObject(clock)
        .preferredColorScheme(.dark)
        .statusBarHidden(immersive)
        .tint(.white)
        .sheet(item:$sourceOrigin,onDismiss:{
            resumeAfterSearch?()
            resumeAfterSearch = nil
        }) { origin in
            NavigationStack {
                MoreSources(origin:origin,play:useSource)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement:.cancellationAction) { Button("取消") { sourceOrigin = nil } } }
            }
        }
        .sheet(item:$timingFilm) { item in
            TimingPanel(item:item)
        }
        .sheet(isPresented: $tracksPanel) { TrackPanel(film: film) }
        .sheet(isPresented: $queue) { queueSheet }
        .task(id: sessionKey) { await resolveAction() }
        .task(id: film.id) { await loadTracks(film) }
        .task(id: stopAt) {
            guard let deadline = stopAt else { return }
            do {
                try await Task.sleep(nanoseconds: UInt64(max(0, deadline.timeIntervalSinceNow) * 1e9))
                try Task.checkCancellation()
                dismiss()
            } catch {}
        }
        .onChange(of: mode) { _ in attempted.removeAll(); switchTo(current ?? start, line: route, resume: true) }
        .onChange(of: clock.requestedStep) { step in
            guard step != 0 else { return }
            clock.requestedStep = 0
            if !locked, swipeEpisodes, let row = adjacent(step) { switchTo(row) }
        }
        .onChange(of: clock.failed) { if $0 { recover() } }
        .onAppear {
            let audio = AVAudioSession.sharedInstance()
            try? audio.setCategory(.playback, mode: .moviePlayback)
            try? audio.setActive(true)
        }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { now in
            let elapsed = now.timeIntervalSince(lastSample)
            let delta = clock.value - lastClock
            if elapsed > 0 && elapsed < 4 && delta > 0 && delta < elapsed * 3 && !clock.failed {
                WatchDay.record(elapsed, current ?? start)
            }
            lastClock = clock.value
            lastSample = now
        }
    }
}
