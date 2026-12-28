import SwiftUI

struct ConnectServer:View {
    @EnvironmentObject var db:Library
    @Environment(\.dismiss) var dismiss
    @State var kind=Provider.dav
    @State var name=""
    @State var address=""
    @State var user=""
    @State var password=""
    @State var error=""
    @State var working=false
    @State var task:Task<Void,Never>?
    var body:some View {
        NavigationStack {
            Form {
                Section {
                    Picker("服务",selection:$kind) {
                        ForEach(Provider.allCases,id:\.self){ p in Text(p.rawValue).tag(p) }
                    }.pickerStyle(.segmented)
                    TextField("显示名称（可选）",text:$name)
                    TextField(kind == .smb ? "smb://192.168.1.8/Movies":"https://",text:$address).keyboardType(.URL)
                } footer:{
                    Text(kind == .smb ? "填写 smb://主机/共享名/子目录，支持 SMB 2/3。用户名留空尝试访客。":kind == .dav ? "填写 WebDAV 目录的最终地址，支持匿名或 Basic 登录。最多扫描 300 个目录。" : "填写服务根地址，保留反向代理子路径。Emby 会自动补上 /emby。")
                }
                if address.lowercased().hasPrefix("http://") {Label("HTTP 明文传输账号和视频，仅在可信局域网使用。",systemImage:"exclamationmark.triangle").foregroundStyle(.orange)}
                Section {
                    TextField("用户名",text:$user).textContentType(.username)
                    SecureField("密码",text:$password).textContentType(.password)
                } footer:{Text("SMB、WebDAV 登录信息或媒体服务器令牌保存在本机钥匙串。请使用只读账号。")}
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                if working { ProgressView("连接并读取媒体库…") }
                else { Button("连接并同步") {working=true;task=Task {await connect()} } }
            }.textInputAutocapitalization(.never).autocorrectionDisabled().disabled(working)
            .navigationTitle("添加服务器").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction){Button("取消"){task?.cancel();dismiss()}} }
        }.interactiveDismissDisabled(working)
    }
    @MainActor func connect() async {
        defer {working=false}
        do {
            guard var u=(kind == .smb ? LAN.share(address):Catalog.web(address)),u.query==nil,u.fragment==nil else {throw Issue("请检查共享路径或服务地址。HTTP 仅支持局域网私有 IPv4 和 .local。")}
            if kind == .emby && u.lastPathComponent.lowercased() != "emby" {u.appendPathComponent("emby")}
            if !u.hasDirectoryPath {u.appendPathComponent("",isDirectory:true)}
            var server=Server(name:name.isEmpty ? (u.host ?? kind.rawValue):name,kind:kind,base:u)
            let token=try await server.login(user,password)
            let rows=try await server.scan(token)
            try Task.checkCancellation()
            try db.install(server,token:token,rows:rows)
            dismiss()
        } catch {self.error=error.localizedDescription}
    }
}

struct ServerSection:View {
    @EnvironmentObject var db:Library
    @State var adding=false
    @State var pending:Server?
    @State var working=false
    @State var note=""
    var browse:(Server)->AnyView
    var body:some View {
        Section {
            Button {adding=true} label:{Label("添加媒体服务器",systemImage:"externaldrive.badge.plus")}
            ForEach(db.servers) { s in
                HStack {
                    NavigationLink {browse(s)} label:{
                        VStack(alignment:.leading) {
                            Text(s.name).bold()
                            Text("\(s.kind.rawValue) · \(db.films.filter{$0.source==s.key}.count) 部").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Menu {
                        Button("同步媒体库"){Task {await reload(s)}}
                        Button("断开并移除索引",role:.destructive){pending=s}
                    } label:{Image(systemName:"ellipsis.circle").font(.title2)}.buttonStyle(.borderless)
                }
            }
            if working {ProgressView("正在同步")}
            if !note.isEmpty {Text(note).font(.footnote)}
        } header:{Text("SMB  /  WebDAV  /  Emby  /  Jellyfin")}
        .disabled(working)
        .sheet(isPresented:$adding){ConnectServer().environmentObject(db)}
        .confirmationDialog("移除该服务器的本机记录、收藏与登录信息？服务器文件将保留。",isPresented:Binding(get:{pending != nil},set:{if !$0 {pending=nil}}),titleVisibility:.visible,presenting:pending){ s in
            Button("断开并移除",role:.destructive){do{try db.detach(s)}catch{db.error=error.localizedDescription}}
        }
    }
    @MainActor func reload(_ s:Server) async {
        working=true;note=""
        defer {working=false}
        do {
            let rows=try await s.scan()
            try db.sync(rows,from:s.key)
            note="\(s.name) 已读取 \(rows.count) 条，旧记录已保留。"
        } catch {note=error.localizedDescription}
    }
}

struct Episodes:View {
    let film:Film
    let items:[Film]
    let play:(Film)->Void
    @State private var selected:Int?
    var body:some View {
        let seasons=Set(items.map{$0.season ?? 1}).sorted()
        let season=selected ?? film.season ?? seasons.first ?? 1
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("选集").font(.title3.bold())
                Spacer()
                Menu("第 \(season) 季") {
                    ForEach(seasons,id:\.self) { n in Button("第 \(n) 季"){selected=n} }
                }
            }
            LazyVGrid(columns:[GridItem(.adaptive(minimum:88))],spacing:10) {
                ForEach(items.filter{($0.season ?? 1)==season}) { row in
                    Button {play(row)} label:{
                        VStack(spacing:5) {
                            Text(row.episode.map{"第 \($0) 集"} ?? row.title).font(.subheadline.bold()).lineLimit(1)
                            Text(row.position>0 ? "续播 "+row.timeText:row.title).lineLimit(1).font(.caption2).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity).padding(8).background(row.id==film.id ? Color.teal.opacity(0.22):Color.secondary.opacity(0.1),in:RoundedRectangle(cornerRadius:10))
                    }.buttonStyle(.plain).accessibilityLabel(row.label+" "+row.title)
                }
            }
        }
    }
}

struct Match:Decodable,Identifiable {
    let id:Int
    let title:String?
    let name:String?
    let release_date:String?
    let first_air_date:String?
    let overview:String?
    let poster_path:String?
    var display:String {title ?? name ?? ""}
    var year:Int? { Int((release_date ?? first_air_date ?? "").prefix(4)) }
    var poster:URL? {poster_path.flatMap{URL(string:"https://image.tmdb.org/t/p/w780"+$0)}}
    struct Results:Decodable {let results:[Match]}
    static func find(_ text:String,tv:Bool) async throws -> [Match] {
        guard let token=Vault.read("TMDB"),!token.isEmpty else {throw Issue("请先在设置中保存 TMDB 读取令牌。")}
        let url=try Net.endpoint(URL(string:"https://api.themoviedb.org/3")!,tv ? "search/tv":"search/movie",["query":text,"language":"zh-CN","include_adult":"false"])
        var req=URLRequest(url:url)
        req.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")
        return try JSONDecoder().decode(Results.self,from:try await Net.data(req)).results
    }
}

struct MetadataOptions:View {
    @AppStorage("autoMeta") var auto=false
    @State var token=""
    @State var saved=Vault.read("TMDB") != nil
    @State var note=""
    var body:some View {
        Section("高清海报与简介") {
            SecureField(saved ? "填写新令牌可替换":"TMDB API Read Access Token",text:$token).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("保存读取令牌") {
                do {
                    try Vault.put(token.trimmingCharacters(in:.whitespacesAndNewlines),"TMDB")
                    saved=true;token="";note="已保存在钥匙串"
                } catch {note=error.localizedDescription}
            }.disabled(token.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            if saved {
                Toggle("进入详情时自动匹配",isOn:$auto)
                Button("删除令牌",role:.destructive){Vault.erase("TMDB");auto=false;saved=false;note=""}
            }
            if !note.isEmpty {Text(note).font(.caption)}
            Text("开启后，缺少资料时会向 TMDB 发送片名查询。只自动采用片名相符且无歧义的结果。也可在详情中自行选择。").font(.footnote)
            Link("TMDB · 获取 API 凭据",destination:URL(string:"https://www.themoviedb.org/settings/api")!)
            Text("This product uses the TMDB API but is not endorsed or certified by TMDB.").font(.caption2).foregroundStyle(.secondary)
        }
    }
}

struct MetadataPanel:View {
    @EnvironmentObject var db:Library
    @AppStorage("autoMeta") var auto=false
    let film:Film
    @State var show=false
    @State var query=""
    @State var tv=false
    @State var results:[Match]=[]
    @State var note=""
    @State var loading=false
    var term:String {
        (film.series ?? film.title).replacingOccurrences(of:#"(?i)[ ._\[(]+(?:19\d\d|20\d\d|720p|1080p|2160p|4k|bluray|web-dl).*"#,with:"",options:.regularExpression).replacingOccurrences(of:".",with:" ")
    }
    var body:some View {
        VStack(alignment:.leading) {
            Button {query=term;tv=film.series != nil;note="";results=[];show=true} label:{Label("匹配海报与简介",systemImage:"wand.and.stars")}.font(.footnote)
            if !show && !note.isEmpty {Text(note).font(.caption).foregroundStyle(.secondary)}
        }.task(id:film.id) {
            guard auto,(film.poster==nil || film.summary?.isEmpty != false),!film.demo else {return}
            query=term;tv=film.series != nil
            await lookup(true)
        }.sheet(isPresented:$show){
            NavigationStack {
                List {
                    TextField("影片或剧集名称",text:$query)
                    Picker("类型",selection:$tv){Text("电影").tag(false);Text("剧集").tag(true)}.pickerStyle(.segmented)
                    Button("搜索 TMDB"){Task {await lookup(false)}}.disabled(loading || query.isEmpty)
                    if loading {ProgressView()}
                    if !note.isEmpty {Text(note).font(.caption)}
                    ForEach(results) { row in
                        Button {apply(row,false);show=false} label:{
                            HStack {
                                AsyncImage(url:row.poster){ image in image.resizable().scaledToFill() } placeholder:{Color.secondary.opacity(0.2)}.frame(width:58,height:84).clipped()
                                VStack(alignment:.leading) {Text(row.display+" · "+(row.year.map(String.init) ?? "—"));Text(row.overview ?? "").font(.caption).lineLimit(3).foregroundStyle(.secondary)}
                            }
                        }
                    }
                }.navigationTitle("选择匹配结果").toolbar{Button("完成"){show=false}}
            }
        }
    }
    @MainActor func lookup(_ automatic:Bool) async {
        loading=true;note="";results=[]
        defer {loading=false}
        do {
            let list=try await Match.find(query,tv:tv)
            try Task.checkCancellation()
            if automatic {
                let exact=list.filter{$0.display.localizedCaseInsensitiveCompare(query) == .orderedSame && (film.year==nil || film.year==$0.year)}
                if exact.count==1 {apply(exact[0],true)} else {note="未能唯一匹配，请手动选择。"}
            } else {results=list;if list.isEmpty {note="没有结果，试试其他片名。"}}
        } catch {if !Task.isCancelled {note=error.localizedDescription}}
    }
    func apply(_ row:Match,_ automatic:Bool) {
        db.change(film.id){ f in
            if let art=row.poster,!automatic || f.poster==nil {f.poster=art;f.externalPoster=true}
            if let text=row.overview,!text.isEmpty,!automatic || f.summary?.isEmpty != false {f.summary=text;f.externalSummary=true}
            if let year=row.year {f.year=year}
        }
        note="已匹配 · "+row.display
    }
}

struct PrivateCover:View {
    let server:Server
    let url:URL
    @State var image:UIImage?
    static let cache=NSCache<NSString,UIImage>()
    var body:some View {
        Group {if let image {Image(uiImage:image).resizable().scaledToFill()} else {Color.clear}}
        .task(id:url) {
            let key=(server.key+url.absoluteString) as NSString
            if let result=Self.cache.object(forKey:key) {image=result;return}
            guard let data=try? await Net.data(server.request(url)),let result=UIImage(data:data) else {return}
            Self.cache.countLimit=28
            Self.cache.setObject(result,forKey:key);image=result
        }
    }
}
