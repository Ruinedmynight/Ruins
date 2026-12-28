import SwiftUI

struct SubPreferences:View {
    @AppStorage("autoOS") var auto=false
    @AppStorage("subLanguage") var lang="zh-cn"
    @State var key=""
    @State var saved=Vault.read("opensubs") != nil
    @State var note=""
    var body:some View {
        Section {
            SecureField(saved ? "输入新 API Key 可替换":"OpenSubtitles API Key",text:$key).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("保存到钥匙串") {
                do { try Vault.put(key.trimmingCharacters(in:.whitespacesAndNewlines),"opensubs");key="";saved=true;note="已保存" }
                catch {note=error.localizedDescription}
            }.disabled(key.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            Link("申请 OpenSubtitles API Key",destination:URL(string:"https://www.opensubtitles.com/en/consumers")!)
            if !note.isEmpty {Text(note).font(.caption)}
            LanguageMenu(lang:$lang)
            if saved {
                Toggle("自动联网匹配",isOn:$auto)
                Button("删除 API Key",role:.destructive){Vault.erase("opensubs");auto=false;saved=false;note=""}
            }
        } header:{Text("在线字幕 · OpenSubtitles")} footer:{
            Text("自动联网匹配默认关闭。开启后，当本地和片源都没有匹配字幕时，会提交片名、年份或季集编号。下载占用服务额度。")
        }
    }
}
struct LanguageMenu:View {
    @Binding var lang:String
    var body:some View {
        Picker("字幕语言",selection:$lang){
            Text("简体中文").tag("zh-cn");Text("繁体中文").tag("zh-tw");Text("中文").tag("zh")
            Text("英语").tag("en");Text("日语").tag("ja");Text("韩语").tag("ko")
        }
    }
}
struct SubFinder:View {
    let film:Film
    let install:([Cue])->Void
    @State var text=""
    @State var episode=""
    @State var season=""
    @State var year=""
    @State var lang="zh-cn"
    @State var results=[SubFile]()
    @State var task:Task<Void,Never>?
    @State var busy=false
    @State var note=""
    var body:some View {
        List {
            Section {
                TextField("片名或剧名",text:$text)
                LanguageMenu(lang:$lang)
                HStack {
                    TextField("年份",text:$year).keyboardType(.numberPad)
                    TextField("季",text:$season).keyboardType(.numberPad)
                    TextField("集",text:$episode).keyboardType(.numberPad)
                }
                Button("搜索在线字幕"){
                    run {
                        results=[]
                        let list=try await OpenSubs.search(text,language:lang,season:Int(season),episode:Int(episode),year:Int(year))
                        try Task.checkCancellation()
                        results=list
                        if list.isEmpty {note="没有结果，可修改片名、语言或年份再试。"}
                    }
                }.disabled(text.isEmpty)
            } footer:{Text("搜索由 OpenSubtitles 提供。轻点结果下载并替换外挂字幕，将使用下载额度。")}
            .disabled(busy)
            if busy {ProgressView()}
            if !note.isEmpty {Text(note)}
            ForEach(results){ row in
                Button {
                    run {
                        let rows=try await OpenSubs.load(row)
                        try Task.checkCancellation()
                        install(rows);note="已应用 \(rows.count) 条字幕，可返回继续播放。"
                    }
                } label:{
                    VStack(alignment:.leading,spacing:7){
                        Text(row.title).font(.headline)
                        Text(row.label).font(.caption).foregroundStyle(.secondary)
                        Text([row.language,row.year.map(String.init),row.season.map{"S\($0)"},row.episode.map{"E\($0)"},"下载 \(row.downloads)"].compactMap{$0}.joined(separator:" · ")).font(.caption)
                    }
                }.disabled(busy)
            }
        }.navigationTitle("在线字幕").navigationBarTitleDisplayMode(.inline)
        .onAppear {
            text=SubFile.term(film);year=film.year.map(String.init) ?? ""
            season=film.season.map(String.init) ?? "";episode=film.episode.map(String.init) ?? ""
            lang=UserDefaults.standard.string(forKey:"subLanguage") ?? "zh-cn"
        }.onDisappear{task?.cancel()}
    }
    @MainActor func run(_ body:@escaping @MainActor () async throws->Void){
        busy=true;note=""
        task=Task {
            defer {busy=false}
            do {try await body()} catch {note=error.localizedDescription}
        }
    }
}
