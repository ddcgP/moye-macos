import SwiftUI
import WebKit

struct LiveReader:View {
    let source:URL
    let localFile:HTMLSource?
    let original:Sheet
    let number:Int
    let close:()->Void
    let insert:(Note)->Void
    let select:(QuestionTarget)->Void
    @StateObject private var reader=WebReader()
    @LocalState private var projected=[Stroke]()
    @LocalState private var restored=false
    @LocalState private var operation:Task<Void,Never>?
    @LocalState private var frozen:Sheet?
    @LocalState private var tool=RegionTool.rectangle
    func snapshot(_ full:Bool,question:Bool=false){
        operation=Task {
            do{
                let n=try await reader.capture(full:full,folder:"")
                try Task.checkCancellation()
                if question,var page=n.pages.first {
                    page.strokes=projected;frozen=page
                } else {insert(n)}
            }catch{reader.message=error.localizedDescription}
        }
    }
    func ask(){
        operation=Task {
            do{
                let value=try await reader.web.evaluateJavaScript("window.getSelection().toString()")
                guard let quote=value as? String,!quote.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{
                    reader.message="请先在网页上拖选文字。";return
                }
                try Task.checkCancellation()
                select(QuestionTarget(pageID:original.id,label:"实时网页 · 第 \(number) 页",quote:quote))
            }catch{reader.message=error.localizedDescription}
        }
    }
    func track() async {
        guard reader.ready,reader.web.url==source,let saved=original.web else{projected=[];return}
        if !restored {
            restored=true
            let y=Int(min(1_000_000,max(0,saved.offset)))
            _=try? await reader.web.evaluateJavaScript("window.scrollTo(0,\(y))")
        }
        guard !original.strokes.isEmpty else{return}
        while !Task.isCancelled {
            if reader.translated {projected=[]} else if let layout=try? await reader.layout(),!Task.isCancelled,reader.web.url==source {
                projected=WebAnchor.project(original,layout.anchors,layout.scroll,reader.web.bounds.width)
            } else {projected=[];return}
            try? await Task.sleep(nanoseconds:250_000_000)
        }
    }
    var body:some View {
        VStack(spacing:0){
            HStack {
                if frozen != nil {
                    Label("圈问",systemImage:"sparkles").foregroundStyle(accent)
                    Picker("",selection:$tool){
                        ForEach([RegionTool.rectangle,.ellipse,.lasso],id:\.self){t in Text(t.rawValue).tag(t)}
                    }.pickerStyle(.segmented).frame(width:245)
                    Spacer()
                    Button("继续浏览"){frozen=nil}
                }else{
                Button("返回原稿",action:close)
                Button{reader.web.goBack()}label:{Image(systemName:"chevron.left")}.disabled(!reader.web.canGoBack)
                Button{reader.web.reload()}label:{Image(systemName:"arrow.clockwise")}
                Text(reader.web.url?.scheme=="inkhtml" ? localFile?.name ?? "HTML" : reader.address).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(reader.address)
                Spacer()
                if reader.loading || reader.capturing {ProgressView().controlSize(.small)}
                Group{
                    TranslateButton(reader:reader)
                    Button("问选中文字"){ask()}
                    Button("圈问"){snapshot(false,question:true)}
                    Button("批注当前屏"){snapshot(false)}.buttonStyle(.borderedProminent)
                    Button("保存整页"){snapshot(true)}
                }.disabled(!reader.ready || reader.capturing)
                }
            }.padding(9)
            ZStack {
                LivePage(reader:reader).allowsHitTesting(!reader.capturing)
                Canvas{context,size in
                    context.withCGContext{c in
                        c.scaleBy(x:size.width/800,y:size.width/800)
                        for line in projected {ink(line,c)}
                    }
                }.allowsHitTesting(false)
                if let s=frozen,let p=s.background(nil) {
                    GeometryReader{g in
                        let w=min(g.size.width,g.size.height*800/height(p))
                        Paper(sheet:s,page:p)
                            .overlay{RegionOverlay(tool:tool,sheet:s,page:p,label:"实时网页 · 第 \(number) 页",selected:select)}
                            .frame(width:w,height:w*height(p)/800)
                            .frame(maxWidth:.infinity,maxHeight:.infinity)
                            .background(Color(white:0.94))
                    }
                }
            }.clipped()
            Text(reader.message.isEmpty ? "实时浏览 · 本页已定位 \(projected.count)/\(original.strokes.count) 笔。批注时在原稿后新增一页，保留旧版。" : reader.message)
                .font(.caption).foregroundStyle(.secondary).padding(6)
        }
        .onAppear{if let localFile {reader.openLocal(localFile)}else{reader.address=source.absoluteString;reader.open()}}
        .task(id:reader.ready){await track()}
        .onDisappear{operation?.cancel();reader.web.stopLoading()}
    }
}

extension Editor {
    var currentWeb:URL? {
        if let link=sheet.web?.url {return link}
        if sheet.page != nil,note.originKey?.hasPrefix("web:")==true {return note.webSource}
        return nil
    }
    func appendWeb(_ n:Note) {
        let destination=min(index+1,note.pages.count)
        note.insertWeb(n,at:destination)
        live=false;reading="原文";matches=[];switchTo(.pen);go(destination);lib.save()
    }
    var askTools:some View {
        HStack(spacing:12){
            ForEach(RegionTool.allCases,id:\.self){t in
                Button{region=t}label:{Label(t.rawValue,systemImage:t.symbol)}
                    .foregroundStyle(region==t ? accent : .primary)
            }
            Text("拖选内容，再说出或键入问题").font(.callout).foregroundStyle(.secondary)
            Spacer()
            Button("退出圈问"){region=nil}.keyboardShortcut(.cancelAction)
        }.padding(.horizontal,14).frame(height:40)
    }
    func toggleRegion(){
        if region != nil {region=nil;return}
        active=nil;focusMode=false
        if reading=="TeX" || reading=="Markdown" {reading="原文"}
        region = .rectangle
    }
    func openTarget(_ value:QuestionTarget){questionTarget=value}
}
