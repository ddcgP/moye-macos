import SwiftUI
import WebKit

// Only touch leaf text. No third-party script runs inside the user's page.
enum WebText {
    static let collect = #"""
    const root=document.querySelector('article')||document.querySelector('main')||document.body;
    if (!root) return [];
    const excluded='math,mjx-container,mjx-assistive-mml,.math,.math-inline,.math-display,.katex,.katex-display,.MathJax,.MathJax_Display,.MathJax_Preview,.ltx_Math,.ltx_equation,.ltx_equationgroup,.equation,.formula,[role="math"],[class*="mathjax" i],[class*="katex" i],[class*="latex" i],[data-mathml],[data-tex],.notranslate,[translate="no"],pre,code,kbd,samp,script,style,noscript,svg,canvas,textarea,select,input,button,form,nav,aside,footer,[contenteditable]:not([contenteditable="false"]),[hidden],[aria-hidden="true"]';
    const math=/(\$\$[\s\S]*?\$\$|\$[^$\n]+?\$|\\\([\s\S]*?\\\)|\\\[[\s\S]*?\\\]|\\begin\{[^}]+\}[\s\S]*?\\end\{[^}]+\}|https?:\/\/\S+)/gu;
    const list=[], strings=[], table=new Map();
    const walker=document.createTreeWalker(root,NodeFilter.SHOW_TEXT);
    while(walker.nextNode()){
      const node=walker.currentNode, el=node.parentElement,raw=node.data;
      if(!el||!raw.trim()||el.closest(excluded)||!el.getClientRects().length||getComputedStyle(el).visibility!=='visible')continue;
      const parts=raw.split(math);
      // Refuse an unmatched TeX delimiter rather than translating part of an equation.
      if(parts.some((p,i)=>i%2===0 && /[$\\]/.test(p)))continue;
      let touched=false;
      const chunks=parts.map((v,i)=>{
        const body=v.trim();
        if(i%2 || !/\p{L}/u.test(body)||body.length>2400)return v;
        const key=body.replace(/\s+/gu,' ');
        if(!table.has(key)){table.set(key,strings.length);strings.push(key)}
        touched=true;
        return {id:table.get(key),before:v.slice(0,v.indexOf(body)),after:v.slice(v.indexOf(body)+body.length)};
      });
      if(touched)list.push({node,raw,chunks});
    }
    globalThis.__inkText={list,tag,href:location.href};
    return strings;
    """#
    static let apply = #"""
    const doc=globalThis.__inkText;
    if(!doc||doc.tag!==tag||doc.href!==location.href)return -1;
    let count=0;
    for(const e of doc.list){
      if(!e.node.isConnected||e.node.data!==e.raw)continue;
      if(e.chunks.some(c=>typeof c!=='string' && !translations[c.id]))continue;
      e.value=e.chunks.map(c=>typeof c==='string'?c:c.before+translations[c.id]+c.after).join('');
      e.node.data=e.value;count++;
    }
    return count;
    """#
    static let restore = #"""
    const doc=globalThis.__inkText;
    if(!doc)return 0;
    let count=0;
    for(const e of doc.list)if(e.node.isConnected&&e.value!==undefined&&e.node.data===e.value){e.node.data=e.raw;count++}
    delete globalThis.__inkText;
    return count;
    """#
    // Read only the displayed translation in the separate Google window.
    static let result = #"""
    for(const selector of ['.HwtZe','.J0lOec','[data-result-index]','.ryNqvb','span[jsname="W297wb"]']){
      const nodes=Array.from(document.querySelectorAll(selector)).filter(el=>el.getClientRects().length);
      if(nodes.length){const t=nodes.map(n=>n.innerText).join('\n').trim();if(t)return t}
    }
    return '';
    """#
    static func batches(_ strings:[String])->[[String]] {
        var all=[[String]](),size=0
        for s in strings {
            let n=s.utf16.count+9
            if all.isEmpty || size+n>2600 || all[all.count-1].count>=40 {all.append([]);size=0}
            all[all.count-1].append(s);size+=n
        }
        return all
    }
    static func numbered(_ batch:[String])->String {
        batch.enumerated().map{"["+String(1001+$0.offset)+"] "+$0.element}.joined(separator:"\n")
    }
    static func parse(_ answer:String,count:Int)->[String]? {
        let pattern=try! NSRegularExpression(pattern:#"[\[［【]\s*(\d{4})\s*[\]］】]"#)
        let t=answer as NSString
        let matches=pattern.matches(in:answer,range:NSRange(location:0,length:t.length))
        guard matches.count==count else{return nil}
        var rows=[String]()
        for (i,m) in matches.enumerated(){
            guard Int(t.substring(with:m.range(at:1)))==1001+i else{return nil}
            let pos=NSMaxRange(m.range),end=i+1<count ? matches[i+1].range.location : t.length
            let line=t.substring(with:NSRange(location:pos,length:end-pos)).trimmingCharacters(in:.whitespacesAndNewlines)
            guard !line.isEmpty else{return nil}
            rows.append(line)
        }
        return rows
    }
}
extension WKWebView {
    @MainActor func inkScript(_ script:String,_ args:[String:Any]=[:]) async throws -> Any? {
        try await withCheckedThrowingContinuation { continuation in
            callAsyncJavaScript(script,arguments:args,in:nil,in:.defaultClient){continuation.resume(with:$0)}
        }
    }
}
@MainActor final class GoogleWindow:NSObject,ObservableObject {
    let web:WKWebView
    override init(){
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        web=WKWebView(frame:CGRect(x:0,y:0,width:780,height:420),configuration:config)
        super.init()
    }
    func address(_ batch:[String]) throws ->URL {
        var link=URLComponents(string:"https://translate.google.com/")!
        link.queryItems=["sl":"auto","tl":"zh-CN","text":WebText.numbered(batch),"op":"translate"].map{URLQueryItem(name:$0.key,value:$0.value)}
        link.percentEncodedQuery=link.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        guard let url=link.url else{throw Problem("无法生成翻译页面。")}
        return url
    }
    func open(_ batch:[String]) throws{
        let url=try address(batch)
        web.load(URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:35))
    }
    func output(_ batch:[String]) async throws ->[String] {
        var last=""
        for _ in 0..<32 {
            try await Task.sleep(nanoseconds:500_000_000)
            guard !web.isLoading,web.url?.host=="translate.google.com",web.url?.scheme=="https" else{continue}
            let value=try await web.inkScript(WebText.result) as? String ?? ""
            if value==last,let rows=WebText.parse(value,count:batch.count) {return rows}
            last=value
        }
        throw Problem("未能读到完整译文，点击「用浏览器翻译」可手动回填。")
    }
}
struct GooglePage:NSViewRepresentable {
    let window:GoogleWindow
    func makeNSView(context:Context)->WKWebView{window.web}
    func updateNSView(_ view:WKWebView,context:Context){}
}

struct TranslateButton:View {
    @ObservedObject var reader:WebReader
    @LocalState private var showing=false
    var body:some View {
        Button(reader.translated ? "恢复原文" : "Google 翻译"){
            if reader.translated {
                Task{
                    do{_=try await reader.web.inkScript(WebText.restore);reader.translated=false;reader.message=""}
                    catch{reader.message="请重新加载网页恢复原文。"}
                }
            } else {showing=true}
        }.disabled(!reader.ready || reader.capturing)
            .sheet(isPresented:$showing){GoogleSheet(reader:reader)}
    }
}

struct GoogleSheet:View {
    @ObservedObject var reader:WebReader
    @StateObject private var window=GoogleWindow()
    @Environment(\.dismiss) var dismiss
    @LocalState private var tag=UUID().uuidString
    @LocalState private var batches=[[String]]()
    @LocalState private var results=[String]()
    @LocalState private var step=0
    @LocalState private var task:Task<Void,Never>?
    @LocalState private var error=""
    @LocalState private var manual=""
    @LocalState private var started=false
    @LocalState private var external=false
    func begin(){
        error="";started=true
        task=Task{
            do {
                while step<batches.count {
                    try Task.checkCancellation()
                    let group=batches[step]
                    let rows:[String]
                    if manual.isEmpty && !external {
                        try window.open(group)
                        rows=try await window.output(group)
                    } else {
                        guard let parsed=WebText.parse(manual,count:group.count) else{throw Problem("编号或段落数不匹配，请检查译文。")}
                        rows=parsed;manual=""
                    }
                    try Task.checkCancellation()
                    results+=rows;step+=1
                    if external && step<batches.count {task=nil;return}
                }
                try Task.checkCancellation()
                let changed=try await reader.web.inkScript(WebText.apply,["tag":tag,"translations":results]) as? Int ?? -1
                guard changed>0 else{throw Problem("页面已变化，请关闭后重试。")}
                reader.translated=true;reader.message="已翻译 \(changed) 处文字 · 可恢复原文"
                dismiss()
            }catch{if !Task.isCancelled{self.error=error.localizedDescription}}
            task=nil
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10){
            HStack{
                Label("Google 翻译 · 简体中文",systemImage:"globe").font(.title3.bold())
                Spacer()
                if task != nil {ProgressView().controlSize(.small)}
                if started {Text("第 \(min(step+1,batches.count)) / \(batches.count) 批")}
                if !external {
                    Button("用浏览器翻译"){
                        task?.cancel();window.web.stopLoading();started=true;external=true;error=""
                    }.disabled(batches.isEmpty || step>=batches.count)
                }
                Button("取消"){task?.cancel();dismiss()}.keyboardShortcut(.cancelAction)
                Button(external ? "填回译文" : started ? "继续" : "开始翻译"){begin()}.buttonStyle(.borderedProminent)
                    .disabled(task != nil || batches.isEmpty || step>=batches.count)
            }
            if !started {
                Text("确认后将下面的正文分 \(batches.count) 批交给 Google 翻译网页。请核对内容，避免提交私密资料。")
                ScrollView{Text(batches.flatMap{$0}.joined(separator:"\n\n")).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(12)}.background(.white)
            } else if external && step<batches.count {
                let batch=batches[step]
                Text("在浏览器打开本批文字，复制带编号的译文，粘贴后点击「填回译文」。浏览器可能记录网址中的正文。")
                HStack{
                    Button("打开 Google 翻译网页"){
                        if let link=try? window.address(batch){NSWorkspace.shared.open(link)}
                    }
                    Button("复制带编号原文"){NSPasteboard.general.clearContents();NSPasteboard.general.setString(WebText.numbered(batch),forType:.string)}
                }
                HStack{
                    ScrollView{Text(WebText.numbered(batch)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(10)}
                    TextEditor(text:$manual).padding(8).background(.white)
                }
            } else {
                GooglePage(window:window)
            }
            if !error.isEmpty {Text(error).foregroundStyle(.red)}
        }.padding(16).frame(width:800,height:470)
        .task{
            do{
                let strings=try await reader.web.inkScript(WebText.collect,["tag":tag]) as? [String] ?? []
                batches=WebText.batches(strings)
                if batches.isEmpty {error="未找到可翻译的正文。图片或扫描页可用圈问。"}
            }catch{self.error=error.localizedDescription}
        }.onDisappear{task?.cancel();window.web.stopLoading()}
    }
}
