import SwiftUI

struct TrackPreferences:View {
    @AppStorage("autoTracks") var auto=true
    @AppStorage("onlineChat") var online=true
    @AppStorage("density") var density=4
    @AppStorage("opacityChat") var opacity=0.88
    @AppStorage("subtitleSize") var size=19.0
    @State var id=""
    @State var secret=""
    @State var saved=Vault.read("dan-keys") != nil
    @State var note=""
    var body:some View {
        Section("字幕与弹幕") {
            Toggle("自动匹配字幕",isOn:$auto)
            Toggle("自动读取片单内的弹幕链接",isOn:$online)
            Stepper("字幕字号 · \(Int(size))",value:$size,in:14...32)
            Stepper("弹幕轨道 · \(density)",value:$density,in:1...6)
            HStack {Text("不透明度");Slider(value:$opacity,in:0.25...1)}
            Text("自动匹配会查询视频所在目录或媒体服务。使用片单提供的外部链接时，设备会连接相应站点。").font(.footnote).foregroundStyle(.secondary)
        }
        Section("弹弹play 剧集搜索") {
            TextField("App ID",text:$id).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("App Secret",text:$secret)
            Button(saved ? "更新凭据":"保存到钥匙串") {
                do {
                    let value=String(decoding:try JSONEncoder().encode([id,secret]),as:UTF8.self)
                    try Vault.put(value,"dan-keys");saved=true;id="";secret="";note="凭据已保存"
                } catch {note=error.localizedDescription}
            }.disabled(id.isEmpty || secret.isEmpty)
            if saved {Button("删除凭据",role:.destructive){Vault.erase("dan-keys");saved=false;note=""}}
            if !note.isEmpty {Text(note).font(.caption)}
            Link("弹弹play 开放平台",destination:URL(string:"https://doc.dandanplay.com/open/")!)
            Text("仅在主动搜索时发送片名和集数。直接加载 XML、JSON 或 TXT 弹幕无需平台凭据。").font(.footnote).foregroundStyle(.secondary)
        }
    }
}

struct TimingPanel: View {
    @EnvironmentObject private var db: Library
    @Environment(\.dismiss) private var dismiss
    let item: Film
    @State private var subtitle: Double
    @State private var comment: Double
    init(item:Film) {
        self.item = item
        _subtitle = State(initialValue:item.subtitleDelay ?? 0)
        _comment = State(initialValue:item.commentDelay ?? 0)
    }
    private func adjustment(_ name:String, _ value:Binding<Double>) -> some View {
        Section {
            HStack {
                Text(name).font(.headline)
                Spacer()
                Text(String(format:"%+.1f 秒",value.wrappedValue)).monospacedDigit()
            }
            HStack {
                ForEach([-1.0,-0.1,0.1,1.0],id:\.self) { delta in
                    Button(String(format:"%+.1f",delta)) {
                        let next = ((value.wrappedValue + delta)*10).rounded()/10
                        value.wrappedValue = min(120,max(-120,next))
                    }.frame(maxWidth:.infinity)
                }
                Button("重置") { value.wrappedValue = 0 }
            }.buttonStyle(.borderless)
        }
    }
    var body:some View {
        NavigationStack {
            Form {
                adjustment("外挂字幕",$subtitle)
                adjustment("弹幕",$comment)
                Text("负值提前，正值延后。保存后仅对当前影片或本集生效。").font(.footnote).foregroundStyle(.secondary)
            }.navigationTitle("时间校准").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement:.confirmationAction) {
                        Button("保存") {
                            db.change(item.id) { row in
                                row.subtitleDelay = subtitle
                                row.commentDelay = comment
                            }
                            dismiss()
                        }
                    }
                }
        }.presentationDetents([.medium,.large])
    }
}

struct TrackPanel:View {
    @EnvironmentObject var db:Library
    @Environment(\.dismiss) var dismiss
    let film:Film
    @State var kind=0
    @State var address=""
    @State var query=""
    @State var episode=""
    @State var note=""
    @State var busy=false
    @State var picks=[BulletAPI.Pick]()
    @State var work:Task<Void,Never>?
    var body:some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {SubFinder(film:film){install($0,false)}} label:{Label("搜索在线字幕",systemImage:"captions.bubble.fill")}
                }
                Section {
                    Picker("来源",selection:$kind){
                        Text("弹幕链接").tag(0);Text("搜弹幕").tag(1);Text("字幕").tag(2)
                    }.pickerStyle(.segmented)
                    if kind==1 {
                        TextField("剧名或片名",text:$query)
                        TextField("集数（可选）",text:$episode)
                        Button("在弹弹play 搜索") { run {
                            picks=try await BulletAPI.search(query,episode)
                            if picks.isEmpty {note="没有搜索结果，请修改片名或集数。"}
                        }}.disabled(query.count<2)
                    } else {
                        TextField(kind==0 ? "XML、JSON、TXT 网址":"SRT、VTT 网址",text:$address).keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                        Button("加载并替换当前"+(kind==0 ? "弹幕":"字幕")) {run {
                            guard let u=Catalog.web(address) else {throw Issue("请使用 HTTPS 或局域网 HTTP 地址。")}
                            let rows=try await Tracks.download(u,server:nil,chat:kind==0)
                            install(rows,kind==0)
                        }}.disabled(address.isEmpty)
                        if kind==2 {
                            Button("重新匹配字幕"){run {install(try await Tracks.subtitle(film,db.server(film)),false)}}
                        }
                    }
                }.disabled(busy)
                if busy {ProgressView("正在获取…")}
                if !note.isEmpty {Text(note).font(.subheadline)}
                if kind==1 {
                    ForEach(picks){ pick in
                        Button(pick.name){run {install(try await BulletAPI.comments(pick.id),true)}}
                    }.disabled(busy)
                }
                Section {
                    Button("清除弹幕",role:.destructive){db.change(film.id){$0.comments=[];$0.muteAutoChat=true};note="已清除弹幕"}
                    Button("清除外挂字幕",role:.destructive){db.change(film.id){$0.subtitles=[];$0.muteAutoSub=true};note="已清除字幕"}
                }.disabled(busy)
            }.navigationTitle("在线弹幕与字幕").navigationBarTitleDisplayMode(.inline)
            .toolbar {Button("完成"){dismiss()}}
            .onAppear {query=film.series ?? film.title;episode=film.episode.map(String.init) ?? "";address=film.commentURL?.absoluteString ?? ""}
            .onChange(of:kind){_ in address=(kind==2 ? film.sidecar:film.commentURL)?.absoluteString ?? "";note=""}
            .onDisappear {work?.cancel()}
        }
    }
    @MainActor func run(_ action:@escaping @MainActor () async throws->Void) {
        busy=true;note=""
        work=Task {
            defer {busy=false}
            do {try await action()} catch {note=error.localizedDescription}
        }
    }
    func install(_ rows:[Cue],_ chat:Bool) {
        guard !Task.isCancelled else {return}
        db.change(film.id){ f in
            if chat {f.comments=rows;f.muteAutoChat=false}
            else {f.subtitles=rows;f.muteAutoSub=false}
        }
        note="已加载 \(rows.count) 条"+(chat ? "弹幕":"字幕")
    }
}

extension Screening {
    @MainActor func loadTracks(_ f:Film) async {
        let server=db.server(f)
        if autoTracks && f.subtitles.isEmpty && f.muteAutoSub != true {
            var rows:[Cue]?
            if !f.local {rows=try? await Tracks.subtitle(f,server)}
            if rows==nil && UserDefaults.standard.bool(forKey:"autoOS") && !Task.isCancelled && db.films.first(where:{$0.id==f.id})?.subtitles.isEmpty==true {
                rows=try? await OpenSubs.auto(f,language:UserDefaults.standard.string(forKey:"subLanguage") ?? "zh-cn")
            }
            if let cues=rows,!Task.isCancelled {
                db.change(f.id){if $0.subtitles.isEmpty && $0.muteAutoSub != true {$0.subtitles=cues}}
            }
        }
        if onlineChat && chat && f.comments.isEmpty && f.muteAutoChat != true,let u=f.commentURL,!Task.isCancelled {
            if let rows=try? await Tracks.download(u,server:nil,chat:true),!Task.isCancelled {
                db.change(f.id){if $0.comments.isEmpty && $0.muteAutoChat != true {$0.comments=rows}}
            }
        }
    }
}
