import AVKit
import SwiftUI
import UniformTypeIdentifiers
import Libmpv

// Serve byte ranges to AVFoundation without putting credentials in a playback URL.
final class RangeLoader:NSObject,AVAssetResourceLoaderDelegate {
    let server:Server
    let url:URL
    let type:String
    var smb:Share?
    var opening:Task<Share,Error>?
    var work=[ObjectIdentifier:Task<Void,Never>]()
    init(_ s:Server,_ u:URL,_ format:String) {
        server=s;url=u
        type=UTType(filenameExtension:format)?.identifier ?? UTType.mpeg4Movie.identifier
    }
    func asset()->AVURLAsset {
        let a=AVURLAsset(url:URL(string:"ruins-media://stream/video.mp4")!)
        a.resourceLoader.setDelegate(self,queue:.main)
        return a
    }
    func resourceLoader(_ resourceLoader:AVAssetResourceLoader,shouldWaitForLoadingOfRequestedResource r:AVAssetResourceLoadingRequest)->Bool {
        let id=ObjectIdentifier(r)
        work[id]=Task { @MainActor [weak self] in
            guard let self else {return}
            defer {self.work[id]=nil}
            do {
                let data=r.dataRequest
                var start=data?.currentOffset ?? 0
                let limit=(data?.requestedOffset ?? 0)+Int64(data?.requestedLength ?? 2)
                var end=data?.requestsAllDataToEndOfResource == true ? Int64.max:limit
                if server.kind == .smb {
                    if opening==nil {opening=Task { [server] in let m=try Share(server);try await m.connect();return m }}
                    guard let connection=try await opening?.value else {throw Issue("共享已断开")}
                    smb=connection
                    let total=try await connection.size(url)
                    if let info=r.contentInformationRequest {
                        info.contentLength=total;info.contentType=type;info.isByteRangeAccessSupported=true
                    } else {
                        end=min(end,total)
                        while start<end {
                            try Task.checkCancellation()
                            let block=try await connection.read(url,start..<min(start+1048576,end))
                            try Task.checkCancellation()
                            guard !block.isEmpty else {throw Issue("共享读取中断")}
                            data?.respond(with:block);start+=Int64(block.count)
                        }
                    }
                    if !r.isCancelled {r.finishLoading()};return
                }
                repeat {
                    var req=try server.request(url)
                    let last=min(end-1,start+1024*1024-1)
                    req.setValue("bytes=\(start)-\(last)",forHTTPHeaderField:"Range")
                    req.setValue("identity",forHTTPHeaderField:"Accept-Encoding")
                    let (bytes,response)=try await Net.client.bytes(for:req)
                    guard let http=response as? HTTPURLResponse,http.statusCode==206,
                          let range=http.value(forHTTPHeaderField:"Content-Range"),range.hasPrefix("bytes \(start)-"),
                          let part=range.split(separator:"/").last,let total=Int64(part) else {
                        bytes.task.cancel()
                        throw Issue("此服务器不支持分段读取，请切换兼容模式。")
                    }
                    end=min(end,total)
                    if let info=r.contentInformationRequest {
                        info.contentLength=total;info.contentType=type;info.isByteRangeAccessSupported=true
                    }
                    if r.contentInformationRequest != nil {bytes.task.cancel();break}
                    let block=try await Task.detached { () throws -> Data in
                        var out=Data()
                        for try await b in bytes.prefix(1024*1024) {out.append(b)}
                        return out
                    }.value
                    try Task.checkCancellation()
                    guard !block.isEmpty else {throw Issue("视频读取中断")}
                    data?.respond(with:block)
                    start+=Int64(block.count)
                } while start<end && !r.isCancelled
                if !r.isCancelled {r.finishLoading()}
            } catch {if !r.isCancelled {r.finishLoading(with:error)}}
        }
        return true
    }
    func resourceLoader(_ resourceLoader:AVAssetResourceLoader,didCancel r:AVAssetResourceLoadingRequest) {work.removeValue(forKey:ObjectIdentifier(r))?.cancel()}
    func stop() {opening?.cancel();smb?.close();work.values.forEach{$0.cancel()};work.removeAll()}
}

final class TouchControl:NSObject,UIGestureRecognizerDelegate {
    var jump:((Double)->Void)?
    var toggle:(()->Void)?
    var episode:((Int)->Void)?
    var boost:((Bool)->Bool)?
    weak var host:UIView?
    let toast=UILabel()
    func attach(_ view:UIView) {
        host=view
        let pan=UIPanGestureRecognizer(target:self,action:#selector(swiped(_:)))
        pan.maximumNumberOfTouches=1
        let tap=UITapGestureRecognizer(target:self,action:#selector(tapped(_:)))
        tap.numberOfTapsRequired=2
        let press = UILongPressGestureRecognizer(target:self,action:#selector(held(_:)))
        press.minimumPressDuration=0.4
        for g in [pan as UIGestureRecognizer,tap,press] {g.delegate=self;g.cancelsTouchesInView=false;view.addGestureRecognizer(g)}
        toast.backgroundColor=UIColor.black.withAlphaComponent(0.72)
        toast.textAlignment = .center;toast.textColor = .white;toast.font = .monospacedDigitSystemFont(ofSize:16,weight:.bold)
        toast.layer.cornerRadius=12;toast.clipsToBounds=true;toast.alpha=0
        view.addSubview(toast)
    }
    func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldRecognizeSimultaneouslyWith otherGestureRecognizer:UIGestureRecognizer)->Bool {
        if otherGestureRecognizer.delegate === self { return false }
        return true
    }
    func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldReceive touch:UITouch)->Bool {
        guard let host else {return false}
        var candidate = touch.view
        while let view = candidate, view !== host {
            if view is UIControl { return false }
            candidate = view.superview
        }
        let y=touch.location(in:host).y
        return y>host.bounds.height*0.18 && y<host.bounds.height*0.78
    }
    @objc func held(_ g:UILongPressGestureRecognizer) {
        if g.state == .began, let host, boost?(true) == true {
            toast.frame = CGRect(x:host.bounds.midX-65,y:host.bounds.midY-22,width:130,height:44)
            toast.text = "快进 2×"
            toast.alpha = 1
            host.bringSubviewToFront(toast)
        } else if [.ended,.cancelled,.failed].contains(g.state) {
            _ = boost?(false)
            toast.alpha = 0
        }
    }
    @objc func tapped(_ g:UITapGestureRecognizer) {
        guard let host else {return}
        let fraction=g.location(in:host).x/max(1,host.bounds.width)
        let step = UserDefaults.standard.integer(forKey:"player.seekStep")
        let seconds = Double([5,10,15,30].contains(step) ? step : 10)
        if fraction<0.33 {jump?(-seconds)} else if fraction>0.67 {jump?(seconds)} else {toggle?()}
    }
    @objc func swiped(_ g:UIPanGestureRecognizer) {
        guard let host else {return}
        let d=g.translation(in:host)
        let sec=Double(d.x/max(1,host.bounds.width))*120
        if abs(d.x)>abs(d.y) && abs(d.x)>10 {
            toast.frame=CGRect(x:host.bounds.midX-65,y:host.bounds.midY-22,width:130,height:44)
            toast.text=String(format:"%+.0f 秒",sec);toast.alpha=1;host.bringSubviewToFront(toast)
            if g.state == .ended {jump?(sec)}
        }
        if g.state == .ended, abs(d.y) > max(60,host.bounds.height*0.15),
           abs(d.y) > abs(d.x)*1.6, UserDefaults.standard.bool(forKey:"player.swipeEpisodes") {
            episode?(d.y < 0 ? 1 : -1)
        }
        if [.ended,.cancelled,.failed].contains(g.state) {toast.alpha=0}
    }
}

final class MovieSurface:UIView {
    override class var layerClass:AnyClass {CAMetalLayer.self}
    override func layoutSubviews(){
        super.layoutSubviews()
        guard let metal=layer as? CAMetalLayer,bounds.width>1,bounds.height>1 else {return}
        let scale=window?.screen.scale ?? UIScreen.main.scale
        metal.contentsScale=scale
        metal.drawableSize=CGSize(width:bounds.width*scale,height:bounds.height*scale)
    }
}
struct MPVView:UIViewRepresentable {
    @ObservedObject var engine:CompatiblePlayer
    let url:URL
    let rate:Float
    @AppStorage("player.frame") private var framing = "fit"
    func makeUIView(context:Context)->UIView {
        let view=MovieSurface(frame:UIScreen.main.bounds)
        view.backgroundColor = .black
        engine.start(view,url,rate)
        engine.applyFrame(framing)
        return view
    }
    func updateUIView(_ view:UIView,context:Context){
        engine.changeSpeed(rate)
        engine.applyFrame(framing)
    }
}

final class CompatiblePlayer:ObservableObject {
    private var handle:OpaquePointer?
    private var speed:Float=1
    private var boosting = false
    private var lastFrame = ""
    func applyFrame(_ frame:String) {
        guard let handle, lastFrame != frame else { return }
        lastFrame = frame
        let ratio = ["4:3","5:4","16:9","16:10","18:9","21:9"].contains(frame) ? frame : "-1"
        mpv_set_property_string(handle,"video-aspect-override",ratio)
        let aspect = frame == "stretch" ? "no" : "yes"
        let pan = frame == "fill" ? "1" : "0"
        mpv_set_property_string(handle,"keepaspect",aspect)
        mpv_set_property_string(handle,"panscan",pan)
    }
    struct Track:Identifiable {
        let id: String
        let title: String
        let selected: Bool
    }
    @Published private(set) var audioTracks = [Track]()
    @Published private(set) var subtitleTracks = [Track]()
    private func string(_ key:String) -> String {
        guard let handle, let p = mpv_get_property_string(handle,key) else { return "" }
        defer { mpv_free(p) }
        return String(validatingUTF8:p) ?? ""
    }
    private func readTracks() {
        var audio = [Track](), subs = [Track]()
        let count = min(256,max(0,Int(string("track-list/count")) ?? 0))
        for n in 0..<count {
            let prefix = "track-list/\(n)/"
            let type = string(prefix+"type")
            guard type == "audio" || type == "sub" else { continue }
            let id = string(prefix+"id")
            guard Int(id) != nil else { continue }
            let parts = ["title","lang","codec"].map { string(prefix+$0) }.filter { !$0.isEmpty }
            let label = parts.isEmpty ? (type == "audio" ? "音轨" : "字幕") : parts.joined(separator:" · ")
            let track = Track(id:id,title:"\(id)  \(label)",selected:flag(prefix+"selected"))
            if type == "audio" { audio.append(track) } else { subs.append(track) }
        }
        audioTracks = audio
        subtitleTracks = subs
    }
    func selectTrack(_ id:String, audio:Bool) {
        guard let handle else { return }
        let property = audio ? "aid" : "sid"
        if mpv_set_property_string(handle,property,id) >= 0 { readTracks() }
    }
    var silent=false
    var width:Double {number("width")}
    private func number(_ key:String)->Double {
        var value=0.0
        guard let handle,mpv_get_property(handle,key,MPV_FORMAT_DOUBLE,&value)>=0,value.isFinite else {return 0}
        return value
    }
    private func flag(_ key:String)->Bool {
        var value:Int32=0
        guard let handle else {return false}
        return mpv_get_property(handle,key,MPV_FORMAT_FLAG,&value)>=0 && value != 0
    }
    func changeSpeed(_ value:Float){
        guard let handle,speed != value else {return}
        speed=value
        if !boosting { mpv_set_property_string(handle,"speed",String(value)) }
    }
    let touch=TouchControl()
    @Published var seconds=0.0
    @Published var total=0.0
    @Published var running=false
    @Published var error=""
    var timer:Timer?
    var resume=0.0
    var finish:(()->Void)?
    var save:((Double,Double)->Void)?
    var last=Date()
    var started=false
    var headers=[String:String]()
    func start(_ view:UIView,_ url:URL,_ rate:Float){
        guard handle==nil,let layer=view.layer as? CAMetalLayer,let ctx=mpv_create() else {error="无法创建 mpv";return}
        layer.framebufferOnly=true
        view.layoutIfNeeded()
        var wid=Int64(Int(bitPattern:Unmanaged.passUnretained(layer).toOpaque()))
        mpv_set_option(ctx,"wid",MPV_FORMAT_INT64,&wid)
        var options=["vo":"gpu-next","gpu-api":"vulkan","gpu-context":"moltenvk","hwdec":"videotoolbox","config":"no","idle":"yes","cache":"yes","demuxer-max-bytes":"32MiB","network-timeout":"15","speed":String(rate),"audio":silent ? "no":"auto"]
        if let agent=headers["user-agent"] {options["user-agent"]=agent}
        if let ref=headers["referer"] {options["referrer"]=ref}
        for (k,v) in options {mpv_set_option_string(ctx,k,v)}
        guard mpv_initialize(ctx)>=0 else {mpv_terminate_destroy(ctx);error="mpv 初始化失败";return}
        handle=ctx;speed=rate
        let location=url.isFileURL ? url.path:url.absoluteString
        let command:[String]=["loadfile",location,"replace"]
        let strings:[UnsafeMutablePointer<CChar>?]=command.map{value in value.withCString{ptr in strdup(ptr)}}
        defer {strings.forEach{free($0)}}
        var args:[UnsafePointer<CChar>?]=[]
        for p in strings {if let p {args.append(UnsafePointer(p))}}
        args.append(nil)
        guard mpv_command_async(ctx,0,&args)>=0 else {error="mpv 无法载入媒体";return}
        touch.attach(view)
        touch.boost = { [weak self] active in
            guard let self, let handle = self.handle, self.boosting != active else { return false }
            if active && (!self.running || self.speed >= 2) { return false }
            self.boosting = active
            let target = active ? "2" : String(self.speed)
            mpv_set_property_string(handle,"speed",target)
            return true
        }
        touch.jump={ [weak self] n in guard let self else {return};self.seek(self.seconds+n) }
        touch.toggle={ [weak self] in self?.toggle() }
        timer=Timer.scheduledTimer(withTimeInterval:0.25,repeats:true){[weak self] _ in self?.poll()}
    }
    func pauseForSource() -> (() -> Void)? {
        guard let handle, !flag("pause"), mpv_set_property_string(handle,"pause","yes") >= 0 else { return nil }
        return { [weak self] in
            guard let ctx = self?.handle else { return }
            mpv_set_property_string(ctx,"pause","no")
        }
    }
    func toggle(){if let handle {mpv_set_property_string(handle,"pause",flag("pause") ? "no":"yes")}}
    func seek(_ t:Double) {
        guard let handle,total>0 else {return}
        var target=min(total,max(0,t))
        mpv_set_property_async(handle,1,"time-pos",MPV_FORMAT_DOUBLE,&target)
    }
    func poll(){
        guard let handle else {return}
        while let event=mpv_wait_event(handle,0),event.pointee.event_id != MPV_EVENT_NONE {
            if event.pointee.event_id == MPV_EVENT_FILE_LOADED { readTracks() }
            if event.pointee.event_id==MPV_EVENT_END_FILE,let ptr=event.pointee.data {
                let end=ptr.assumingMemoryBound(to:mpv_event_end_file.self).pointee
                if end.reason==MPV_END_FILE_REASON_ERROR {timer?.invalidate();running=false;error="mpv 无法播放该线路，请切换来源";return}
                if end.reason==MPV_END_FILE_REASON_EOF {timer?.invalidate();running=false;seconds=0;save?(0,total);finish?();return}
            }
        }
        total=number("duration")
        running = !flag("pause") && !flag("core-idle")
        if resume>0 && total>0 {seek(resume);resume=0;return}
        seconds=max(0,number("time-pos"))
        if seconds>0 {started=true}
        if started && Date().timeIntervalSince(last)>10 {save?(seconds,total);last=Date()}
    }
    func stop() {
        timer?.invalidate()
        boosting = false
        lastFrame = ""
        if started && seconds>0 {save?(seconds,total)}
        if let ctx=handle {handle=nil;mpv_terminate_destroy(ctx)}
    }
}

struct CompatibleScreen:View {
    let film:Film
    let headers:[String:String]
    let speed:Float
    let captions:Bool
    let delay:Double
    let chat:Bool
    let done:()->Void
    @EnvironmentObject var db:Library
    @EnvironmentObject var position:PlaybackClock
    @StateObject var engine=CompatiblePlayer()
    @State var ready:URL?
    @State var temp:URL?
    @AppStorage("subtitleSize") var size=19.0
    @State var slider:Double?
    private var trackMenu: some View {
        Menu {
            if !engine.audioTracks.isEmpty {
                Section("音轨") {
                    ForEach(engine.audioTracks) { track in
                        Button { engine.selectTrack(track.id,audio:true) } label: {
                            Label(track.title,systemImage:track.selected ? "checkmark" : "speaker.wave.2")
                        }
                    }
                }
            }
            if !engine.subtitleTracks.isEmpty {
                Section("内嵌字幕") {
                    Button("关闭内嵌字幕") { engine.selectTrack("no",audio:false) }
                    ForEach(engine.subtitleTracks) { track in
                        Button { engine.selectTrack(track.id,audio:false) } label: {
                            Label(track.title,systemImage:track.selected ? "checkmark" : "captions.bubble")
                        }
                    }
                }
            }
        } label: { Label("音轨与内嵌字幕",systemImage:"waveform.circle").labelStyle(.iconOnly).font(.title2) }
    }
    var body:some View {
        VStack {
            if !engine.error.isEmpty {Text(engine.error).foregroundColor(.white)}
            else if let ready {
                ZStack {
                    MPVView(engine:engine,url:ready,rate:speed)
                    if chat && !film.comments.isEmpty {MovingChat(film:film,time:engine.seconds - (film.commentDelay ?? 0),running:engine.running,speed:speed)}
                    VStack {
                        Spacer()
                        if captions,let cue=film.subtitles.last(where:{$0.start<=engine.seconds-delay && engine.seconds-delay<$0.end}) {
                            Text(cue.text).font(.system(size:CGFloat(size))).bold().background(.black.opacity(0.5))
                        }
                    }.allowsHitTesting(false).padding()
                }
                HStack {
                    Button {engine.toggle()} label:{Image(systemName:engine.running ? "pause.fill":"play.fill")}
                    Text(clock(slider ?? engine.seconds))
                    Slider(value:Binding(get:{slider ?? min(engine.seconds,engine.total)},set:{slider=$0}),in:0...max(1,engine.total),onEditingChanged:{ editing in
                        if !editing,let t=slider {engine.seek(t);slider=nil}
                    }).disabled(engine.total<=0)
                    Text(clock(engine.total))
                    if !engine.audioTracks.isEmpty || !engine.subtitleTracks.isEmpty { trackMenu }
                }.font(.caption.monospacedDigit()).padding(.horizontal)
            } else {ProgressView("正在临时缓存服务器原片…")}
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
        .onChange(of:engine.error){value in if !value.isEmpty {position.failed=true}}
        .onChange(of:engine.seconds){t in if t>=0 {position.value=t;position.duration=engine.total}}
        .task {await prepare()}
        .onDisappear {
            engine.stop()
            if let temp {try? FileManager.default.removeItem(at:temp)}
        }
    }
    func clock(_ t:Double)->String {String(format:"%02d:%02d",Int(t)/60,Int(t)%60)}
    @MainActor func prepare() async {
        position.pauseForSource = { [weak engine] in engine?.pauseForSource() }
        engine.headers=headers
        engine.resume=film.position
        engine.touch.episode = { [weak position] step in position?.episode(step) }
        position.jump={ [weak engine] t in engine?.seek(t) }
        engine.finish=done
        engine.save={ [db,film] t,d in db.change(film.id){$0.duration=d;$0.position=t;$0.watched=Date()} }
        guard let u=film.url else {engine.error="地址无效";return}
        do {
            if let s=db.server(film) {
                if s.kind == .smb {
                    let share=try Share(s)
                    try await share.connect()
                    defer {share.close()}
                    let size=try await share.size(u)
                    let dest=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+film.format)
                    FileManager.default.createFile(atPath:dest.path,contents:nil)
                    let file=try FileHandle(forWritingTo:dest)
                    defer {try? file.close()}
                    var offset:Int64=0
                    do {
                        while offset<size {
                            try Task.checkCancellation()
                            let chunk=try await share.read(u,offset..<min(size,offset+2097152))
                            guard !chunk.isEmpty else {throw Issue("SMB 读取中断")}
                            try file.write(contentsOf:chunk)
                            offset+=Int64(chunk.count)
                        }
                        temp=dest;ready=dest;return
                    } catch {try? FileManager.default.removeItem(at:dest);throw error}
                }
                let (file,response)=try await Net.client.download(for:s.request(u))
                try Net.check(response);try Task.checkCancellation()
                let suffix=Film.formats.contains(film.format) ? film.format:"mp4"
                let dest=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+"."+suffix)
                try FileManager.default.moveItem(at:file,to:dest)
                temp=dest;ready=dest
            } else {ready=u}
        } catch {engine.error=error.localizedDescription}
    }
}
