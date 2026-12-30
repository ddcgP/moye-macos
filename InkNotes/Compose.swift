import SwiftUI
import WebKit
import PDFKit

@MainActor final class Typesetter:NSObject,ObservableObject,WKNavigationDelegate {
    @Published var message="正在载入离线排版引擎…"
    @Published var ready=false
    var height=0.0
    var source=""
    var loaded=false
    var generation=0
    let web=WKWebView(frame:CGRect(x:0,y:0,width:540,height:450))
    let width=530.0
    weak var input:NSTextView?
    func start(_ url:URL?=nil){
        guard let file=url ?? Bundle.main.url(forResource:"index",withExtension:"html",subdirectory:"Typeset") else{message="排版资源缺失";return}
        web.navigationDelegate=self
        web.setValue(false,forKey:"drawsBackground")
        web.loadFileURL(file,allowingReadAccessTo:file.deletingLastPathComponent())
    }
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!){loaded=true;render(source)}
    func render(_ text:String){
        source=text;ready=false;generation+=1
        guard loaded else{return}
        let id=generation
        message="排版中…"
        Task{
            try? await Task.sleep(nanoseconds:180_000_000)
            guard generation==id else{return}
            do{
                let result:Any? = try await withCheckedThrowingContinuation { cont in web.callAsyncJavaScript("window.queue=(window.queue||Promise.resolve()).catch(()=>{}).then(()=>draw(src,w));return await window.queue",arguments:["src":text,"w":width],in:nil,in:.page){ cont.resume(with:$0) } }
                guard generation==id,let h=result as? NSNumber else{return}
                height=h.doubleValue
                ready=height>0 && !source.isEmpty && height<12000
                message=ready ? "排版完成 · 源码可再次编辑" : "请分段输入 Markdown 或公式"
            }catch{if generation==id{message="排版失败，请检查公式。"+error.localizedDescription}}
        }
    }
    func capture() async throws->Data{
        let cfg=WKPDFConfiguration()
        cfg.rect=CGRect(x:0,y:0,width:width,height:height)
        cfg.allowTransparentBackground=true
        let data=try await web.pdf(configuration:cfg)
        guard let doc=PDFDocument(data:data),doc.pageCount==1 else{throw Problem("请缩短内容。")}
        return data
    }
}
struct PreviewWeb:NSViewRepresentable{
    let engine:Typesetter
    func makeNSView(context:Context)->WKWebView{engine.web}
    func updateNSView(_ v:WKWebView,context:Context){}
}
struct ComposeView:View {
    var initial:String
    var save:(String,Data,Double)->Void
    @Environment(\.dismiss) var dismiss
    @StateObject var engine=Typesetter()
    @LocalState var text=""
    @LocalState var busy=false
    func insert(_ s:String){
        if let v=NSApp.keyWindow?.firstResponder as? NSTextView,v.isEditable{
            v.insertText(s,replacementRange:v.selectedRange())
        }else{text+=s}
    }
    var body:some View{
        VStack(spacing:0){
            HStack{
                Label("Markdown 与 LaTeX",systemImage:"function").font(.title2.bold())
                Spacer()
                Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
                Button("放入笔记"){
                    busy=true
                    Task{
                        do {let data=try await engine.capture();save(text,data,engine.height/engine.width);dismiss()}
                        catch {busy=false;engine.message=error.localizedDescription}
                    }
                }.keyboardShortcut(.return,modifiers:.command).buttonStyle(.borderedProminent).disabled(!engine.ready || busy)
            }.padding(18)
            Divider()
            HStack{
                Button("标题"){insert("## ")}
                Button("加粗"){insert("**重点**")}
                Button("行内公式"){insert("$x^2$")}
                Button("分式"){insert(#"$$\frac{a}{b}$$"#)}
                Button("积分"){insert(#"$$\int_a^b f(x)\,dx$$"#)}
                Menu("建筑与结构"){
                    Button("简支梁 · 均布荷载最大弯矩"){insert(#"$$M_{\max}=\frac{qL^2}{8}$$"#)}
                    Button("简支梁 · 均布荷载最大挠度"){insert(#"$$\delta_{\max}=\frac{5qL^4}{384EI}$$"#)}
                    Button("矩形截面惯性矩"){insert(#"$$I_x=\frac{bh^3}{12}$$"#)}
                    Button("传热阻"){insert(#"$$R=\sum_i\frac{d_i}{\lambda_i}$$"#)}
                }.fixedSize()
                Spacer()
                Text("⌘ ↩  插入").foregroundStyle(.secondary)
            }.padding(12)
            Divider()
            HStack(spacing:0){
                TextEditor(text:$text).font(.system(size:15,design:.monospaced)).padding(12).disabled(busy)
                Divider()
                PreviewWeb(engine:engine).frame(width:540).background(.white)
            }
            Divider()
            HStack{Text(engine.message).lineLimit(2);Spacer();Text("本地排版")}.foregroundStyle(.secondary).padding(12)
        }.frame(width:930,height:550).background(Color(white:0.98)).tint(accent)
        .onAppear{text=initial;engine.source=initial;engine.start()}
        .onChange(of:text){_,new in engine.render(new)}
    }
}
