import SwiftUI

struct TrackEntry:View {
    let film:Film
    @State var visible=false
    var body:some View {
        Button {visible=true} label:{
            HStack(spacing:12) {
                Image(systemName:"text.bubble.fill").foregroundStyle(.teal).font(.title2)
                VStack(alignment:.leading,spacing:4) {
                    Text("在线弹幕与字幕").font(.subheadline.bold())
                    Text("链接导入 · 剧集搜索 · 字幕匹配").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName:"chevron.right").font(.caption.bold())
            }.padding(14).background(Color.teal.opacity(0.11),in:RoundedRectangle(cornerRadius:16))
        }.buttonStyle(.plain).sheet(isPresented:$visible){TrackPanel(film:film)}
    }
}

extension Film {
    func visibleComments(at time:Double,count:Int)->[Cue] {
        var low=0,high=comments.count
        while low<high {
            let m=(low+high)/2
            if comments[m].start<=time {low=m+1} else {high=m}
        }
        return comments[max(0,low-count)..<low].filter{$0.end>time}
    }
}

struct MovingChat:View {
    let film:Film
    let time:Double
    let running:Bool
    let speed:Float
    @AppStorage("density") var density=4
    @AppStorage("opacityChat") var opacity=0.88
    @State var reference=Date()
    var body:some View {
        GeometryReader { p in
            TimelineView(.animation(minimumInterval:1/30,paused:!running)) { tick in
                let t=time+(running ? min(0.4,max(0,tick.date.timeIntervalSince(reference)))*Double(speed):0)
                ForEach(Array(film.visibleComments(at:t,count:density).enumerated()),id:\.offset){ i,cue in
                    let width=max(45,CGFloat(cue.text.count)*18)
                    Text(cue.text).font(.system(size:17,weight:.bold)).foregroundColor(.white).shadow(color:.black,radius:2).fixedSize().opacity(opacity)
                        .offset(x:p.size.width-CGFloat((t-cue.start)/6)*(p.size.width+width),y:CGFloat(i*25+16))
                }
            }
        }.onChange(of:time){_ in reference=Date()}.clipped().allowsHitTesting(false)
    }
}
