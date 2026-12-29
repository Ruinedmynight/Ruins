import SwiftUI

struct EpisodePrompt:View {
    let clock:PlaybackClock
    let intro:Int
    let outro:Int
    let auto:Bool
    let next:Film?
    let hide:()->Void
    let play:(Film)->Void
    var body:some View {
        TimelineView(.periodic(from:.now,by:1)) { _ in
            let left=clock.duration-clock.value
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    if intro>0 && clock.duration>Double(intro+45) && clock.value>1 && clock.value<Double(intro) {
                        Button {clock.jump?(Double(intro))} label:{Label("跳过片头",systemImage:"forward.end.fill")}
                            .font(.subheadline.bold()).padding(12).background(.ultraThinMaterial,in:Capsule())
                    } else if let next, outro > 0, clock.duration > Double(intro+outro+45), left > 0, left <= Double(outro), (!auto || left > 15) {
                        Button { play(next) } label: { Label("跳过片尾",systemImage:"forward.end.fill") }
                            .font(.subheadline.bold()).padding(12).background(.ultraThinMaterial,in:Capsule())
                    } else if let next,auto,clock.duration>45,left>0,left<=15 {
                        HStack(spacing:12) {
                            Button {play(next)} label:{
                                HStack {
                                    Cover(film:next).frame(width:66,height:42).clipShape(RoundedRectangle(cornerRadius:7))
                                    VStack(alignment:.leading) {
                                        Text("下一集 · \(Int(ceil(left))) 秒").foregroundStyle(.mint).font(.caption.bold())
                                        Text(next.title).lineLimit(1).font(.subheadline.bold())
                                    }
                                }
                            }
                            Button(action:hide){Image(systemName:"xmark.circle.fill").padding(5)}.accessibilityLabel("隐藏预告")
                        }.padding(9).frame(maxWidth:290).background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:16))
                    }
                }.padding(.horizontal,16).padding(.bottom,72)
            }
        }
    }
}

struct BridgeOptions:View {
    @State private var address=""
    @State private var key=""
    @State private var note=""
    @State private var saved=Vault.read("bridge.config") != nil
    var body:some View {
        Form {
            Section("Windows 配套服务") {
                TextField("http://192.168.1.8:17606/rpc",text:$address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("本次启动的 Token",text:$key)
                Button(saved ? "更新连接":"保存连接"){
                    do {
                        guard let u=Catalog.web(address),u.path.hasSuffix("/rpc"),u.query==nil,!key.isEmpty else {throw Issue("请输入服务窗口中的 /rpc 地址和令牌。")}
                        let raw=String(decoding:try JSONEncoder().encode([u.absoluteString,key]),as:UTF8.self)
                        try Vault.put(raw,"bridge.config")
                        saved=true;key="";note="已保存。请启用订阅内对应的 JAR 站点。"
                    } catch {note=error.localizedDescription}
                }
                if saved {Button("移除连接",role:.destructive){Vault.erase("bridge.config");saved=false;note="";address=""}}
                if !note.isEmpty {Text(note).font(.footnote)}
            }
            Section("连接方法") {
                Text("1. 在同一可信网络的电脑上运行 Start.cmd，填写电脑的局域网 IPv4。")
                Text("2. 把窗口里的 Bridge 地址和 Token 填到上方。重启服务后请更新令牌。")
                Text("3. 回到订阅页添加窗口中的 TVBox 地址，打开该订阅并启用 JS 或 JAR 示例。")
                Text("JAR 在电脑上运行，仅调用 plugins.properties 登记的 JVM 类。Android DEX 与依赖 Android 系统的插件不适用。HTTP 为明文，切勿将服务暴露到公网。").font(.footnote).foregroundStyle(.secondary)
            }
        }.navigationTitle("JAR 连接").navigationBarTitleDisplayMode(.inline)
    }
}

struct MomentMenu:View {
    let clock:PlaybackClock
    let id:UUID
    @State private var marks=[Int]()
    var storage:String {"moments."+id.uuidString}
    func save(_ times:[Int]) {
        marks=times.sorted()
        UserDefaults.standard.set(marks,forKey:storage)
    }
    func stamp(_ seconds:Int)->String {
        String(format:"%02d:%02d:%02d",seconds/3600,seconds/60%60,seconds%60)
    }
    var body:some View {
        Menu {
            Button {
                let now=Int(max(0,min(9999999,clock.value)))
                if !marks.contains(now){save(marks+[now])}
            } label:{Label("标记此刻",systemImage:"bookmark.fill")}.disabled(marks.count>=40)
            ForEach(marks,id:\.self){t in
                Button(stamp(t)){clock.jump?(Double(t))}
            }
            if !marks.isEmpty {
                Menu("移除标记") {
                    ForEach(marks,id:\.self){t in
                        Button(stamp(t),role:.destructive){save(marks.filter{$0 != t})}
                    }
                }
            }
        } label:{Image(systemName:marks.isEmpty ? "bookmark":"bookmark.fill").foregroundStyle(.mint).padding(6)}
        .accessibilityLabel("播放时间标记")
        .onAppear {marks=UserDefaults.standard.array(forKey:storage) as? [Int] ?? []}
    }
}

struct SeekPanel:View {
    let filmID:UUID
    let clock:PlaybackClock
    @State private var preview:Double?
    func stamp(_ value:Double)->String {
        let seconds=Int(min(9999999,max(0,value)))
        return String(format:"%02d:%02d:%02d",seconds/3600,seconds/60%60,seconds%60)
    }
    var body:some View {
        TimelineView(.periodic(from:.now,by:0.5)){_ in
            if clock.duration.isFinite && clock.duration>0 && clock.value.isFinite && clock.jump != nil {
                HStack(spacing:12) {
                    Button {clock.jump?(max(0,clock.value-15))} label:{Image(systemName:"gobackward.15").padding(6)}
                    VStack(spacing:0) {
                        Slider(value:Binding(get:{min(clock.duration,max(0,preview ?? clock.value))},set:{preview=$0}),in:0...clock.duration,onEditingChanged:{dragging in
                            if !dragging,let t=preview {clock.jump?(t);preview=nil}
                        }).tint(.mint)
                        HStack {Text(stamp(preview ?? clock.value));Spacer();Text(stamp(clock.duration))}.font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    MomentMenu(clock:clock,id:filmID)
                    Button {clock.jump?(min(clock.duration,clock.value+15))} label:{Image(systemName:"goforward.15").padding(6)}
                }.font(.title3).padding(.horizontal,14)
            }
        }
    }
}
struct ResolvingCard:View {
    let film:Film
    let message:String
    var body:some View {
        ZStack {
            Cover(film:film).blur(radius:24).opacity(0.36)
            LinearGradient(colors:[.black.opacity(0.45),.black],startPoint:.top,endPoint:.bottom)
            VStack(spacing:14){
                ProgressView().tint(.mint)
                Text(film.series ?? film.title).font(.headline).lineLimit(2)
                Text(message).font(.caption).foregroundStyle(.secondary)
            }.padding(24)
        }.clipped()
    }
}
extension Screening {
    @MainActor func resolveAction() async {
        guard let action=activeAction else {return}
        reason="";phase="正在连接片源…"
        do {
            var target:URL, webpage=action.web
            if let site=action.site {
                guard box.active.contains(where:{$0.id==site.id}) else {throw Issue("请先在订阅中启用对应站点。")}
                phase="正在获取 "+site.engine+" 播放地址…"
                let data:Data
                if site.type==4 && site.plugin==nil {
                    data=try await BoxFeed.get(site.endpoint(["play":action.raw,"flag":action.flag]))
                } else {
                    data=try await site.rpc("play",id:action.raw,flag:action.flag)
                }
                (target,webpage)=try BoxSite.playback(data,base:site.api)
                try Task.checkCancellation()
                if !webpage {
                    let options=BoxSite.playbackOptions(data,base:site.api)
                    pageLinks=options.0
                    qualityNames = Dictionary(uniqueKeysWithValues: BoxSite.playbackChoices(data,base:site.api).map { ($0.url,$0.name) })
                    streamHeaders=options.1
                }
            } else {
                guard let u=Catalog.web(action.raw) else {throw Issue("网页地址无效。")}
                target=u
            }
            try Task.checkCancellation()
            if webpage {
                phase="正在读取网页视频…"
                let options=try await WebSession.page(target)
                try Task.checkCancellation()
                guard let first=options.first else {throw Issue("未找到可用的视频标签。")}
                pageLinks=options;target=first
            }
            resolved=target
        } catch {
            guard !Task.isCancelled else {return}
            reason=error.localizedDescription
            clock.failed=true
        }
    }
}

struct SegmentActions:View {
    @ObservedObject var clock:PlaybackClock
    var body:some View {
        Menu {
            Button("设当前位置为 A 点"){
                clock.clearLoop()
                clock.pointA=max(0,clock.value)
            }.disabled(clock.duration<=2 || clock.jump==nil)
            if let a=clock.pointA {
                Button("设 B 点并循环"){
                    if clock.value>=a+1 {clock.pointB=clock.value;clock.repeatSegment()}
                }.disabled(clock.value<a+1)
                Button("清除循环",role:.destructive){clock.clearLoop()}
            }
        } label:{Label("A–B 片段循环",systemImage:"repeat")}
    }
}
struct SegmentStatus:View {
    let a:Double
    let b:Double?
    let reset:()->Void
    func stamp(_ t:Double)->String {String(format:"%02d:%02d",Int(t)/60,Int(t)%60)}
    var body:some View {
        HStack {
            Image(systemName:"repeat")
            Text("A  "+stamp(a))
            Text(b.map{"B  "+stamp($0)} ?? "请在至少 1 秒后设置 B 点")
            Spacer()
            Button("清除",action:reset)
        }.font(.caption.monospacedDigit()).foregroundStyle(.mint).padding(.horizontal,22).padding(.vertical,4)
    }
}
