import AVFoundation
import Foundation

@main struct FrameCheck {
    static func main() async throws {
        let base=URL(string:"http://127.0.0.1:53951/spider/mock/3/")!
        func query(_ method:String,_ body:[String:String]) async throws ->[String:Any] {
            var req=URLRequest(url:base.appendingPathComponent(method),timeoutInterval:10)
            req.setValue("simulator-only",forHTTPHeaderField:"X-Ruins-Session")
            req.setValue("application/json",forHTTPHeaderField:"Content-Type")
            req.httpMethod="POST"
            req.httpBody=try JSONSerialization.data(withJSONObject:body)
            let (data,response)=try await URLSession.shared.data(for:req)
            precondition((response as? HTTPURLResponse)?.statusCode==200)
            return try JSONSerialization.jsonObject(with:data) as! [String:Any]
        }
        let search=try await query("search",["wd":"Island"])
        let id=(search["list"] as! [[String:String]])[0]["vod_id"]!
        let detail=try await query("detail",["id":id])
        let path=(detail["list"] as! [[String:String]])[0]["vod_play_url"]!
        let player=try await query("play",["id":String(path.split(separator:"$")[1])])
        let link=URL(string:player["url"] as! String)!
        precondition(link.host=="127.0.0.1" && link.port==53951)
        let (bytes,response)=try await URLSession.shared.data(from:link)
        precondition((response as? HTTPURLResponse)?.statusCode==200)
        let file=URL(fileURLWithPath:CommandLine.arguments[1])
        try bytes.write(to:file)
        let asset=AVURLAsset(url:file)
        let tracks=try await asset.loadTracks(withMediaType:.video)
        let reader=try AVAssetReader(asset:asset)
        let output=AVAssetReaderTrackOutput(track:tracks[0],outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA])
        reader.add(output)
        precondition(reader.startReading())
        var count=0
        while count<24,let sample=output.copyNextSampleBuffer() {
            guard CMSampleBufferGetImageBuffer(sample) != nil else {fatalError("no frame")}
            count+=1
        }
        reader.cancelReading()
        precondition(count==24)
        print("PASS: iOS simulator NodeMobile fixture search, detail, play, HTTP transfer and 24 AVFoundation frames")
    }
}
