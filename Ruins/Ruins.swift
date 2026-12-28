import SwiftUI
import AVFoundation

struct Cover: View {
    @EnvironmentObject var db:Library
    let film: Film
    @State private var still: UIImage?
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                LinearGradient(colors:[.indigo,.teal.opacity(0.8),.black],startPoint:.topLeading,endPoint:.bottomTrailing)
                Image(systemName:film.local ? "film":"play.circle").font(.largeTitle).foregroundStyle(.white.opacity(0.55))
                if film.demo {
                    Image(uiImage:UIImage(named:film.address) ?? UIImage()).resizable().scaledToFill()
                } else if let poster=film.poster,let server=db.server(film),film.externalPoster != true {
                    PrivateCover(server:server,url:poster)
                } else if let image = still,film.poster==nil {
                    Image(uiImage:image).resizable().scaledToFill()
                } else if let url=film.poster {
                    AsyncImage(url:url) { phase in
                        if let image=phase.image { image.resizable().scaledToFill() }
                    }
                }
            }.frame(width:proxy.size.width,height:proxy.size.height).clipped()
        }.task(id:film.id) {
            still=nil
            guard film.local,film.poster==nil, let url=film.url else { return }
            let maker=AVAssetImageGenerator(asset:AVURLAsset(url:url))
            maker.appliesPreferredTrackTransform=true
            maker.maximumSize=CGSize(width:960,height:960)
            if let frame=try? await maker.image(at:CMTime(seconds:0.5,preferredTimescale:600)), !Task.isCancelled {
                still=UIImage(cgImage:frame.image)
            }
        }
    }
}

func downloadList(_ url:URL) async throws -> [Film] {
    let (bytes,response) = try await URLSession.shared.bytes(from:url)
    guard let http=response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { throw Issue("服务器未返回有效片单。") }
    var data=Data()
    for try await byte in bytes.prefix(4_000_001) { data.append(byte) }
    return try Catalog.read(data)
}

struct LinkForm: View {
    @EnvironmentObject var db: Library
    @Environment(\.dismiss) var dismiss
    @State var list = false
    @State var pageVideo=false
    @State var name = ""
    @State var address = ""
    @State var error = ""
    @State var busy = false
    var body: some View {
        NavigationStack {
            Form {
                Picker("类型", selection: $list) {
                    Text("视频直链").tag(false)
                    Text("网络片单").tag(true)
                }.pickerStyle(.segmented)
                if !list { TextField("片名（可选）", text: $name);Toggle("解析 HTML5 网页视频",isOn:$pageVideo) }
                TextField("https://", text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Text(list ? "订阅 JSON 或 M3U 片单，可在片单页刷新，支持 HTTPS 和局域网 HTTP。" : "支持视频直链。网页模式读取页面公开的视频标签和媒体链接。").font(.footnote).foregroundStyle(.secondary)
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                Button(busy ? "正在读取…" : "添加到媒体库") { Task { await submit() } }
            }.disabled(busy).navigationTitle("添加网络地址").interactiveDismissDisabled(busy)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(busy) } }
        }
    }
    @MainActor func submit() async {
        guard let url = Catalog.web(address) else { error = "请输入 HTTPS 或局域网 HTTP 地址。"; return }
        busy = true
        defer { busy = false }
        do {
            if list {
                let rows = try await downloadList(url)
                try db.sync(rows,from:url.absoluteString)
            } else {
                var f=Film(title:name.isEmpty ? (url.lastPathComponent.isEmpty ? "网络视频":url.lastPathComponent):name,group:pageVideo ? "网页视频":"网络直链",address:url.absoluteString)
                if pageVideo {f.action=MediaAction(site:nil,flag:"HTML5",raw:url.absoluteString,web:true)}
                try db.add([f])
            }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
