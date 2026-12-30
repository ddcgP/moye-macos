import SwiftUI

enum WebClip {
    static func source(_ raw:String)->URL? {
        let input=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !input.contains(where:{$0.isWhitespace}),
              var c=URLComponents(string:input),let scheme=c.scheme?.lowercased(),
              ["http","https"].contains(scheme),let host=c.host,!host.isEmpty,
              c.user==nil,c.password==nil else{return nil}
        c.scheme=scheme;c.host=host.lowercased()
        if c.path.isEmpty {c.path="/"}
        return c.url
    }

}
import WebKit
import PDFKit

@MainActor final class WebReader:NSObject,ObservableObject,WKNavigationDelegate {
    let local=LocalHTMLHandler()
    let web:WKWebView
    @Published var address=""
    @Published var ready=false
    @Published var translated=false
    @Published var loading=false
    @Published var message=""
    @Published var capturing=false
    override init(){
        let config=WKWebViewConfiguration()
        config.setURLSchemeHandler(local,forURLScheme:"inkhtml")
        config.websiteDataStore = .nonPersistent()
        web=WKWebView(frame:CGRect(x:0,y:0,width:900,height:540),configuration:config)
        super.init()
        web.navigationDelegate=self
        web.allowsBackForwardNavigationGestures=true
    }
    func open(){
        let raw=address.trimmingCharacters(in:.whitespacesAndNewlines)
        let candidate=(!raw.contains(":") && raw.contains(".") && !raw.hasPrefix("/")) ? "https://"+raw : raw
        guard let url=WebClip.source(candidate) else{message="请填写完整的 http 或 https 网址";return}
        translated=false;ready=false;loading=true;message=""
        web.load(URLRequest(url:url,timeoutInterval:30))
    }
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping (WKNavigationActionPolicy)->Void){
        let url=action.request.url
        let native=url?.scheme=="inkhtml" && local.document?.id==url?.host
        let online=url.flatMap{WebClip.source($0.absoluteString)} != nil
        let allowed=native || (online && (local.document==nil || action.navigationType == .linkActivated || webView.url?.scheme=="https"))
        decisionHandler(allowed && !capturing && !action.shouldPerformDownload ? .allow : .cancel)
    }
    func webView(_ webView:WKWebView,didStartProvisionalNavigation navigation:WKNavigation!){
        translated=false;ready=false;loading=true;message=""
    }
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!){
        loading=false;ready=true;address=web.url?.absoluteString ?? address
    }
    func failed(_ error:Error){
        if (error as NSError).code==NSURLErrorCancelled{return}
        loading=false;ready=false;message=error.localizedDescription
    }
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error){failed(error)}
    func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error){failed(error)}
    func webViewWebContentProcessDidTerminate(_ webView:WKWebView){loading=false;ready=false;message="网页已关闭，请重新打开"}
    func capture(full:Bool,folder:String) async throws -> Note {
        guard let url=web.url,ready,let source=(url.scheme=="inkhtml" ? local.document?.url : WebClip.source(url.absoluteString)) else{throw Problem("请先打开网页")}
        capturing=true;defer{capturing=false}
        let title=web.title?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        let layout=try await layout()
        let w=web.bounds.width
        var sheets=[Sheet]()
        func append(_ bytes:Data,_ offset:CGFloat,_ span:CGFloat){
            let anchors=layout.anchors.filter{$0.y+$0.h>=offset && $0.y<offset+span}
            let layer=WebLayer(address:source.absoluteString,title:title,captured:Date(),offset:offset,width:w,anchors:anchors,offline:bytes)
            sheets.append(Sheet(web:layer))
        }
        if full {
            let total=layout.total
            guard total>0,w>=100,total<=200000 else{throw Problem("页面过长或无法分页，请使用「批注当前屏」")}

            var y:CGFloat=0
            while y<total {
                try Task.checkCancellation()
                let span=min(floor(w*1.38),total-y)
                let config=WKPDFConfiguration()
                config.rect=CGRect(x:0,y:y,width:w,height:span)
                let bytes=try await web.pdf(configuration:config)
                guard PDFDocument(data:bytes)?.pageCount==1 else{throw Problem("无法分页，请改用当前屏")}
                append(bytes,y,span);y+=span
            }
        } else {
            let image=try await web.takeSnapshot(configuration:nil)
            var rect=CGRect(origin:.zero,size:image.size)
            let bytes=NSMutableData()
            guard let cg=image.cgImage(forProposedRect:nil,context:nil,hints:nil),
                let consumer=CGDataConsumer(data:bytes),let c=CGContext(consumer:consumer,mediaBox:&rect,nil) else{throw Problem("无法固定当前画面")}
            c.beginPDFPage(nil);c.draw(cg,in:rect);c.endPDFPage();c.closePDF()
            append(bytes as Data,layout.scroll,web.bounds.height)
        }
        guard web.url==url,ready else{throw Problem("页面发生变化，请重新批注")}
        var result=Note(title:title.isEmpty ? source.host ?? "网页批注" : title,folder:folder,pages:sheets)
        if let localFile=local.document,source.scheme=="inkhtml" {result.html=[localFile.id:localFile]}
        return result
    }
}

struct LivePage:NSViewRepresentable {
    let reader:WebReader
    func makeNSView(context:Context)->WKWebView{reader.web}
    func updateNSView(_ view:WKWebView,context:Context){}
}

struct WebClipView:View {
    @ObservedObject var lib:Library
    let folder:String
    var initialURL:URL?=nil
    var append:((Note)->Void)?=nil
    @Environment(\.dismiss) var dismiss
    @StateObject private var reader=WebReader()
    @LocalState private var job:Task<Void,Never>?
    @LocalState private var draft:Note?

    @LocalState private var mode=Mode.pen
    @LocalState private var region:RegionTool?
    @LocalState private var target:QuestionTarget?
    @LocalState private var undo=[(Int,[Stroke])]()
    @LocalState private var discard=false
    @LocalState private var closing=false
    func capture(_ full:Bool){
        reader.message=""
        job=Task{
            do {
                let n=try await reader.capture(full:full,folder:folder)
                try Task.checkCancellation()

                reader.web.window?.makeFirstResponder(nil);draft=n;PencilButton.shared.start()
            }catch{if !Task.isCancelled {reader.message=error.localizedDescription}}
        }
    }
    func leave(_ close:Bool){
        closing=close
        if draft?.research != nil || draft?.pages.contains(where:{!$0.strokes.isEmpty})==true {discard=true}
        else {reset(close)}
    }
    func reset(_ close:Bool){
        job?.cancel();draft=nil;region=nil;undo=[];PencilButton.shared.stop()
        if close {dismiss()}
    }
    var body:some View {
        VStack(spacing:0){
            HStack {
                Button("取消"){leave(true)}
                if draft != nil {
                    Button("返回网页"){leave(false)}
                    TextField("笔记标题",text:Binding(get:{draft?.title ?? ""},set:{draft?.title=$0}))
                    ForEach([Mode.pen,.mark,.erase],id:\.self){tool in
                        Button{mode=tool;region=nil}label:{Image(systemName:tool.icon).foregroundStyle(tool==mode ? accent : Color.primary)}.help(tool.rawValue)
                    }
                    if mode != .erase {HoverNibControl()}
                    Menu("圈问"){
                        ForEach(RegionTool.allCases,id:\.self){t in Button(t.rawValue){region=t}}
                        Button("退出圈问"){region=nil}
                    }.fixedSize()
                    Button{if let (i,lines)=undo.popLast(){draft?.pages[i].strokes=lines}}label:{Image(systemName:"arrow.uturn.backward")}.disabled(undo.isEmpty).keyboardShortcut("z")
                    Button(append==nil ? "保存为笔记" : "插入当前笔记"){
                        guard let n=draft else{return}
                        PencilButton.shared.stop();dismiss();if let append {append(n)}else{lib.add(n);lib.save()}
                    }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                } else {
                    Button("本地 HTML…"){
                        let panel=NSOpenPanel();panel.allowedContentTypes=[.html]
                        if panel.runModal() == .OK,let file=panel.url {
                            job=Task{
                                do{
                                    let n=try await reader.importHTML(file,folder)
                                    try Task.checkCancellation()
                                    dismiss()
                                    if let append {append(n)} else{lib.add(n);lib.save()}
                                }catch{reader.message=error.localizedDescription}
                            }
                        }
                    }.disabled(reader.loading || reader.capturing)
                    TextField("粘贴网页地址 https://…",text:$reader.address).onSubmit{reader.open()}.disabled(reader.capturing)
                    Button("打开"){reader.open()}.disabled(reader.capturing)
                    if reader.loading || reader.capturing {ProgressView().controlSize(.small)}
                    Group{
                        TranslateButton(reader:reader)
                        Button("批注当前屏"){capture(false)}
                        Button("导入整页"){capture(true)}.buttonStyle(.borderedProminent)
                    }.disabled(!reader.ready || reader.capturing || reader.address != reader.web.url?.absoluteString)
                }
            }.textFieldStyle(.roundedBorder).padding(14)
            Divider()
            ZStack{
                LivePage(reader:reader).opacity(draft==nil ? 1 : 0).allowsHitTesting(draft==nil && !reader.capturing).accessibilityHidden(draft != nil)
                if let n=draft {
                    ScrollView{
                        LazyVStack(spacing:12){
                            ForEach(Array(n.pages.enumerated()),id:\.element.id){i,s in
                                let p=s.background(nil)
                                let brush=Stroke(color:mode == .mark ? 4 : 2,size:mode == .mark ? 20 : 3,marker:mode == .mark,points:[])
                                Paper(sheet:s,page:p,mode:mode,brush:brush,commit:{lines in
                                    guard let old=draft?.pages[i].strokes else{return}
                                    undo.append((i,old));if undo.count>80{undo.removeFirst()}
                                    draft?.pages[i].strokes=lines
                                }).frame(width:800,height:height(p)).shadow(radius:2)
                                .overlay{
                                    if let region {
                                        RegionOverlay(tool:region,sheet:s,page:p,label:"网页草稿 · 第 \(i+1) 页"){target=$0}
                                    }
                                }
                            }
                        }.padding(.vertical,12)
                    }.background(Color(white:0.94))
                }
            }
            Divider()
            Text(region != nil ? "圈问 · 直接拖选内容，点击钢笔返回书写" : draft != nil ? "已固定版面 · 选择钢笔、荧光笔或橡皮。保存后可继续编辑。" : reader.message.isEmpty ? "先浏览到想标记的位置。当前屏保留眼前画面，整页按已加载内容分页。关闭后清除本次浏览会话。" : reader.message)
                .font(.callout).foregroundStyle(.secondary).lineLimit(2).padding(10)
        }.frame(width:850,height:535).interactiveDismissDisabled()
        .sheet(item:$target){item in
            QuestionPanel(target:item){question,answer in draft?.record(item,question,answer);region=nil}
        }
        .alert("放弃未保存的批注？",isPresented:$discard){
            Button("继续批注",role:.cancel){}
            Button("放弃",role:.destructive){reset(closing)}
        }
        .onAppear{if let initialURL {reader.address=initialURL.absoluteString;reader.open()}}
        .onDisappear{job?.cancel();reader.web.stopLoading()}
    }
}
