import AppKit
import WebKit

// Exercise the same async function body and isolated document used by the iOS client.
@MainActor final class Smoke:NSObject,WKNavigationDelegate,WKScriptMessageHandlerWithReply {
    let js=try! String(contentsOfFile:"Runtime/Spider.js",encoding:.utf8)
    var browser:WKWebView!
    var cases=[(String,[String:String],String)]()
    func start(){
        let cfg=WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        cfg.userContentController.addScriptMessageHandler(self,contentWorld:.page,name:"ruinsFetch")
        browser=WKWebView(frame:CGRect(x:0,y:0,width:390,height:740),configuration:cfg)
        browser.navigationDelegate=self
        let rule="var rule={host:'https://example.org',searchUrl:'/search?wd=**',搜索:'.row;a&&Text;img&&src;span&&Text;a&&href'}"
        cases.append((rule,["mode":"drpy","op":"search","wd":"test","pg":"1","base":"https://example.org"],"https://example.org/item"))
        cases.append(("export default {search(w){return {name:w}}}",["op":"search","wd":"Ruins"],"Ruins"))
        let jar=try! Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1]))
        cases.append((jar.base64EncodedString(),["mode":"jar","site":"csp_Guide","op":"play","id":"sample"],"https://example.org/sample.mp4"))
        browser.loadHTMLString("<!doctype html><meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; script-src 'unsafe-eval'; base-uri 'none'; form-action 'none'\"><body></body>",baseURL:nil)
    }
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!){advance()}
    func userContentController(_ controller:WKUserContentController,didReceive message:WKScriptMessage,replyHandler:@escaping (Any?,String?)->Void) {
        guard let params=message.body as? [String:String],params["url"]=="https://example.org/search?wd=test" else {exit(2)}
        replyHandler(["code":200,"content":"<div class='row'><a href='/item'>影片</a><img src='/p.jpg'><span>2026</span></div>"],nil)
    }
    func advance(){
        if cases.isEmpty {print("PASS: WebKit async bridge, drpy DOM, ES default and compressed JAR playback");exit(0)}
        let (source,payload,match)=cases.removeFirst()
        browser.callAsyncJavaScript(js,arguments:["source":source,"payload":payload],in:nil,in:.page){result in
            switch result {
            case .success(let value):
                guard let s=value as? String,s.contains(match) else {print("Unexpected output",value as Any);exit(3)}
                self.advance()
            case .failure(let error):print(error as NSError);exit(4)
            }
        }
    }
}
@main struct Main {
@MainActor static func main(){
let app=NSApplication.shared
let smoke=Smoke()
smoke.start()
DispatchQueue.main.asyncAfter(deadline:.now()+30){print("WebKit timeout");exit(5)}
app.run()

}
}
