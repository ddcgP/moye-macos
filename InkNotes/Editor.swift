import SwiftUI
import PDFKit
struct Editor:View {
    @ObservedObject var lib:Library
    @LocalState var region:RegionTool?
    @LocalState var questionTarget:QuestionTarget?
    @LocalState var live=false
    @LocalState var addingWeb=false
    @LocalState var webInput:URL?
    @ObservedObject var translations:Translations
    @LocalState var reading="原文"
    @LocalState var askTranslation=false
    @Binding var note:Note
    @LocalState var doc:PDFDocument?
    @LocalState var index=0
    @LocalState var mode=Mode.pen
    @LocalState var color=0
    @LocalState var thickness=3.0
    @LocalState var zoom=1.0
    @LocalState var pinch:Double?
    @LocalState var focusMode=false
    @LocalState var sidebar=true
    @LocalState var connections=false
    @LocalState var oldTitle=""
    @LocalState var active:UUID?
    @LocalState var research=false
    @LocalState var composing=false
    @LocalState var draftSource=""
    @LocalState var editBlock:Block?
    @LocalState var editPage=0
    @LocalState var position:Int?=0
    @LocalState var search=""
    @LocalState var matches=[Int]()
    @LocalState var finding=false
    @LocalState var opacity=0.32
    @LocalState var bookmarks=false
    @LocalState var undoStack=[(UUID,[Stroke])]()
    @LocalState var redoStack=[(UUID,[Stroke])]()
    @LocalState var confirm=false
    init(lib:Library,note:Binding<Note>,initial:Note){
        self.lib=lib; _note=note;translations=lib.translations
        let last=UserDefaults.standard.string(forKey:"page."+initial.id.uuidString)
        let start=initial.pages.firstIndex{$0.id.uuidString==last} ?? 0
        _position=State(initialValue:start);_index=State(initialValue:start)
        _doc=State(initialValue:initial.pdf.flatMap{PDFDocument(data:$0)})
        _mode=State(initialValue:initial.hasSource ? .pen : .type)
    }
    var sheet:Sheet {note.pages[min(index,note.pages.count-1)]}
    func go(_ i:Int){index=i;position=i;active=nil}
    func icon(_ symbol:String,_ hint:String,_ action:@escaping ()->Void)->some View{
        Button(action:action){Image(systemName:symbol).font(.system(size:16)).frame(width:27,height:27)}.buttonStyle(.plain).help(hint)
    }
    var header:some View {
        HStack{
            icon("chevron.left",lib.history.isEmpty ? (lib.showingMap ? "返回导图" : "返回笔记库") : "返回上一条笔记"){lib.save();lib.current=lib.history.popLast()}
            TextField("标题",text:$note.title).font(.title2.bold()).textFieldStyle(.plain)
            if let source=currentWeb {
                Button(live ? "原稿" : source.scheme=="inkhtml" ? "打开 HTML" : "实时网页"){live.toggle();region=nil;active=nil;reading="原文";focusMode=false;research=false;connections=false}
                if source.scheme != "inkhtml" {
                Link(destination:source){Image(systemName:"globe")}.help("打开原网页 · "+source.absoluteString)
                    .contextMenu{Button("复制原网址"){NSPasteboard.general.clearContents();NSPasteboard.general.setString(source.absoluteString,forType:.string)}}
                }
            }
            Button{live=false;research.toggle();connections=false}label:{Label("Codex",systemImage:"sparkles")}.buttonStyle(.borderedProminent).keyboardShortcut("j")
            Button("∑  排版"){beginMarkup(selected?.text ?? "",selected)}.keyboardShortcut("m",modifiers:[.command,.shift]).help("编辑选中块，或在 PDF 后插入排版页")
            icon("link","笔记关联与反向链接"){live=false;connections.toggle();research=false}.foregroundStyle(connections ? accent : Color.primary)
            icon("arrow.up.left.and.arrow.down.right","专注阅读"){live=false;focusMode=true;switchTo(.read)}
            icon("magnifyingglass","查找 PDF 和笔记文字"){live=false;finding.toggle()}.keyboardShortcut("f")
            icon("photo","插入图片"){photo()}
            Text(lib.status).font(.caption).foregroundStyle(.secondary)
            icon(note.star ? "star.fill":"star","收藏"){note.star.toggle()}.foregroundStyle(note.star ? .orange : Color.primary)
            Menu {
                Button("未分类"){note.folder=""}
                ForEach(lib.db.folders,id:\.self){ f in Button(f){note.folder=f}}
            } label:{Label(note.folder.isEmpty ? "移动" : note.folder,systemImage:"folder")}.fixedSize()
            Menu{
                Button("带批注的 PDF…"){lib.export(note,pdf:true)}
                Button("跨端批注网页 HTML…"){lib.portable(note)}
                Button("可编辑笔记 JSON…"){lib.export(note)}
            } label:{Label("导出",systemImage:"square.and.arrow.up")}.fixedSize()
        }.padding(.horizontal,16).padding(.vertical,10)
    }
    func switchTo(_ m:Mode){
        region=nil;mode=m;active=nil
        if m == .mark {color=4}
        if m == .pen {color=0}
    }
    func replay(_ redo:Bool){
        guard let pair=redo ? redoStack.popLast() : undoStack.popLast(),
            let i=note.pages.firstIndex(where:{$0.id==pair.0 || $0.translation?.id==pair.0}) else{return}
        let translated=note.pages[i].id != pair.0
        let old=(pair.0,translated ? note.pages[i].translation!.ink : note.pages[i].strokes)
        if redo {undoStack.append(old)}else{redoStack.append(old)}
        if translated {note.pages[i].translation?.ink=pair.1} else {note.pages[i].strokes=pair.1}
        if index != i {go(i)}
    }
    var tools:some View {
        HStack(spacing:8){
            icon("sidebar.left","页面缩略图"){sidebar.toggle()}
            Divider()
            ForEach(Mode.allCases,id:\.self){m in
                Button{switchTo(m)}label:{
                    VStack(spacing:3){
                        Image(systemName:m.icon).font(.system(size:16)).frame(height:20)
                        Text(m == .erase ? "橡皮" : m.rawValue).font(.system(size:10))
                    }.frame(width:42,height:46).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(mode==m ? accent : .primary)
                .background(mode==m ? accent.opacity(0.1) : .clear,in:RoundedRectangle(cornerRadius:10))
            }
            Divider()
            Button{toggleRegion()}label:{
                VStack(spacing:3){Image(systemName:"sparkle.magnifyingglass").font(.system(size:17));Text("圈问").font(.system(size:10))}.frame(width:42,height:46)
            }.buttonStyle(.plain).foregroundStyle(region==nil ? Color.primary : accent).keyboardShortcut("k",modifiers:[.command,.option])
            icon("arrow.uturn.backward","撤销笔迹"){replay(false)}.disabled(undoStack.isEmpty)
            icon("arrow.uturn.forward","重做笔迹"){replay(true)}.disabled(redoStack.isEmpty)
            Spacer()
            icon("minus.magnifyingglass","缩小"){zoom=max(0.4,zoom-0.1)}
            Button("\(Int(round(zoom*100)))%"){zoom=1}.buttonStyle(.plain)
            icon("plus.magnifyingglass","放大"){zoom=min(3,zoom+0.1)}
            icon(sheet.marked ? "bookmark.fill":"bookmark","书签"){note.pages[index].marked.toggle()}.foregroundStyle(accent)
            Menu {
                Button("插入网址…"){webInput=nil;addingWeb=true}
                Button("插入 PDF 或 HTML 文件…"){
                    let panel=NSOpenPanel();panel.allowedContentTypes=[.pdf,.html]
                    if panel.runModal() == .OK,let url=panel.url {attach(url)}
                }
                Button("插入空白页"){insert(false)}
                Button("插入横线页"){insert(true)}
                Button("复制本页"){var s=sheet;s.id=UUID();s.items=s.items.map{var b=$0;b.id=UUID();return b};note.pages.insert(s,at:index+1);go(index+1)}
                Button("前移一页"){note.pages.swapAt(index,index-1);go(index-1)}.disabled(index==0)
                Button("后移一页"){note.pages.swapAt(index,index+1);go(index+1)}.disabled(index+1==note.pages.count)
                Button("删除本页",role:.destructive){confirm=true}.disabled(note.pages.count==1)
            }label:{Image(systemName:"doc.badge.plus")}.fixedSize().help("管理页面")
        }.frame(height:48).padding(.horizontal,14).padding(.vertical,5)
    }
    func insert(_ ruled:Bool){note.pages.insert(Sheet(ruled:ruled),at:index+1);go(index+1)}
    var pages:some View {
        ScrollViewReader { proxy in
            VStack{
            Picker("",selection:$bookmarks){Text("页面").tag(false);Text("书签").tag(true)}.labelsHidden().pickerStyle(.segmented).padding(8)
            ScrollView {
                LazyVStack(spacing:14){
                    ForEach(Array(note.pages.enumerated()).filter{!bookmarks || $0.element.marked},id:\.element.id){i,s in
                        let p=s.background(doc)
                        Button{go(i)}label:{
                            VStack{
                                Paper(sheet:s,page:p).frame(width:94,height:94*height(p)/800)
                                    .allowsHitTesting(false).border(index==i ? accent : .gray.opacity(0.3),width:index==i ? 2 : 1)
                                HStack{if s.marked {Image(systemName:"bookmark.fill").foregroundStyle(accent)};Text("\(i+1)").font(.caption)}
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).id(i)
                    }
                }.padding(.vertical)
            }.onChange(of:index){_,i in proxy.scrollTo(i,anchor:.center)}
            }
        }.frame(width:150).background(Color(white:0.97))
    }
    func pageView(_ i:Int,_ s:Sheet,_ w:CGFloat)->some View{
        let p=s.background(doc)
        let selected=s.items.first{$0.id==active}
        var base=s
        if selected != nil {base.blocks=s.items.filter{$0.id != active}}
        let brush=Stroke(color:color,size:thickness*(mode == .mark ? 6 : 1),marker:mode == .mark,opacity:mode == .mark ? opacity : nil,points:[])
        return ZStack(alignment:.topLeading){
            Paper(sheet:base,page:p,mode:mode,brush:brush,commit:{lines in
                guard let j=note.pages.firstIndex(where:{$0.id==s.id}) else{return}
                undoStack.append((s.id,note.pages[j].strokes));if undoStack.count>80{undoStack.removeFirst()}
                redoStack=[];note.pages[j].strokes=lines
            },moveText:{point in selectBlock(i,point)})
            if let tool=region {
                RegionOverlay(tool:tool,sheet:s,page:p,label:"第 \(i+1) 页",selected:openTarget)
            }
            if let item=selected {
                FloatingBlock(block:item,scale:w/800,limit:height(p),change:{replace($0)},delete:{removeBlock(item.id)}).id(item.id)
            }
        }.frame(width:w,height:w*height(p)/800).clipped()
        .shadow(color:.black.opacity(0.1),radius:4,y:2)
    }
    var canvas:some View {
        GeometryReader { g in
            let w=max(120,g.size.width-52)*zoom
            ScrollView([.horizontal,.vertical]){
                LazyVStack(spacing:18){
                    ForEach(Array(note.pages.enumerated()),id:\.element.id){i,s in
                        HStack(alignment:.top,spacing:14){
                            let width=reading=="对照" ? (w-14)/2 : w
                            if reading=="原文" || reading=="对照" {pageView(i,s,width)}
                            if reading != "原文" {translationView(s,width)}
                        }.id(i)
                    }
                }.scrollTargetLayout().frame(width:w).padding(24).frame(minWidth:g.size.width,alignment:.top)
            }.scrollPosition(id:$position,anchor:.top)
             .simultaneousGesture(MagnifyGesture().onChanged{e in
                if pinch==nil{pinch=zoom}
                zoom=min(3,max(0.4,(pinch ?? 1)*e.magnification))
             }.onEnded{_ in pinch=nil})
             .dropDestination(for:URL.self){urls,_ in
                guard let url=urls.first else{return false}
                if let web=WebClip.source(url.absoluteString){webInput=web;addingWeb=true;return true}
                guard url.isFileURL,["pdf","html","htm"].contains(url.pathExtension.lowercased()) else{return false}
                attach(url);return true
             }
             .onChange(of:position){_,value in if let i=value,note.pages.indices.contains(i){index=i}}
        }.background(Color(white:0.926))
    }
    var body:some View {
        VStack(spacing:0){
            if !focusMode {header;Divider()}
            if live,let source=currentWeb {
                LiveReader(source:source,localFile:note.html?[source.host ?? ""],original:sheet,number:index+1,close:{live=false},insert:appendWeb,select:openTarget).id(sheet.id)
            } else {
            if !focusMode {tools;Divider();if region != nil {askTools} else {settings};Divider()};if finding {findBar;Divider()}
            if note.hasSource {translationBar;Divider()}
            HStack(spacing:0){
                if sidebar && !focusMode {pages;Divider()}
                if reading=="TeX" {SourcePanel(note:note)} else {canvas}
                if research && !focusMode {Divider();Research(full:{askTranslation=true},note:$note,doc:doc,index:index,compose:{beginMarkup($0,nil)},close:{research=false})}
                if connections && !focusMode {Divider();LinksPanel(lib:lib,note:$note,open:$connections)}
            }
            Divider()
            HStack{
                if focusMode {Button("退出专注阅读"){focusMode=false}.keyboardShortcut(.cancelAction)}
                else {PenStatus(mode:mode)}
                Spacer()
                icon("chevron.left","上一页"){go(index-1)}.disabled(index==0)
                Text("\(index+1) / \(note.pages.count)").monospacedDigit()
                icon("chevron.right","下一页"){go(index+1)}.disabled(index+1>=note.pages.count)
                Spacer()
                Button("＋ 加页"){insert(false)}.buttonStyle(.plain).foregroundStyle(accent)
            }.padding(.horizontal,20).padding(.vertical,4)
            }
        }.background(.white)
        .sheet(isPresented:$addingWeb,onDismiss:{PencilButton.shared.start()}){WebClipView(lib:lib,folder:note.folder,initialURL:webInput,append:appendWeb)}
        .sheet(item:$questionTarget){target in
            QuestionPanel(target:target){q,result in note.record(target,q,result);lib.save();region=nil}
        }
        .alert("用 Codex 翻译全文？",isPresented:$askTranslation){
            Button("取消",role:.cancel){}
            Button("开始翻译"){translations.start(note,lib);reading="对照";research=false;sidebar=false}
        }message:{Text("将未译 PDF 和网页快照的文字（含本机 OCR 结果）发送给 Codex，使用当前账号额度。离开笔记后继续，退出应用后可手动续翻。")}
        .sheet(isPresented:$composing){ComposeView(initial:draftSource,save:putMarkup)}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didResignActiveNotification)){_ in PencilButton.shared.stop()}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)){_ in PencilButton.shared.start()}
        .onDisappear{PencilButton.shared.stop()}
        .onAppear{
            PencilButton.shared.start()
            oldTitle=note.title
            if !lib.history.isEmpty || lib.showingMap{connections=true}
            else if translations.jobs[note.id] != nil {sidebar=false}
        }
        .onChange(of:sheet.id){_,page in UserDefaults.standard.set(page.uuidString,forKey:"page."+note.id.uuidString)}
        .onChange(of:note.title){_,new in
            if !oldTitle.isEmpty,oldTitle != new,note.formerNames?.contains(oldTitle) != true {note.formerNames=(note.formerNames ?? [])+[oldTitle]}
        }
        .background{
            HStack{
                Button(""){switchTo(.pen)}.keyboardShortcut("p",modifiers:[.command,.shift])
                Button(""){switchTo(.type);selectBlock(index,CGPoint(x:48,y:66))}.keyboardShortcut("t",modifiers:[.command,.shift])
                Button(""){beginMarkup("$$x^2$$",nil)}.keyboardShortcut("e",modifiers:[.command,.shift])
            }.hidden()
        }
        .alert("删除本页及批注？",isPresented:$confirm){
            Button("取消",role:.cancel){}
            Button("删除",role:.destructive){let old=index;go(max(0,index-1));note.pages.remove(at:old);undoStack=[];redoStack=[];matches=[]}
        }
    }
}
extension Editor {
    func beginMarkup(_ source:String,_ block:Block?){
        editBlock=block?.image==nil || block?.markup==true ? block : nil
        editPage=note.pages.firstIndex(where:{$0.items.contains(where:{$0.id==editBlock?.id})}) ?? index
        draftSource=source;composing=true
    }
    func putMarkup(_ text:String,_ data:Data,_ ratio:Double){
        guard note.pages.indices.contains(editPage) else{return}
        let page=note.pages[editPage]
        let h=height(page.background(doc))
        let y=max(50,page.items.map{$0.origin.y+$0.h+16}.max() ?? 50)
        var b=editBlock ?? Block(origin:CGPoint(x:48,y:y),width:650)
        b.image=data;b.text=text;b.markup=true;b.ratio=ratio
        if editBlock==nil && (page.hasSource || (y+b.h>h && !page.items.isEmpty)){
            note.pages.insert(Sheet(),at:editPage+1);editPage+=1;b.origin.y=48
        }
        let limit=height(note.pages[editPage].background(doc))
        if b.h+b.origin.y>limit {b.width=max(1,(limit-b.origin.y-4)/ratio)}
        if editBlock != nil {replace(b)}else{note.pages[editPage].items.append(b)}
        go(editPage);switchTo(.type);active=b.id
    }
    func attach(_ url:URL){
        if ["html","htm"].contains(url.pathExtension.lowercased()){
            lib.importLocalHTML(url,folder:note.folder,into:note.id,after:sheet.id){destination in
                reading="原文";matches=[];switchTo(.pen);go(destination)
            }
            return
        }
        do{
            let result=try mergedPDF(note,try Data(contentsOf:url),after:index)
            note=result;doc=result.pdf.flatMap{PDFDocument(data:$0)}
            matches=[];switchTo(.pen);go(index+1)
        }catch{lib.problem=error.localizedDescription}
    }
    var selected:Block? {
        guard let active else{return nil}
        for s in note.pages {if let b=s.items.first(where:{$0.id==active}){return b}}
        return nil
    }
    func replace(_ b:Block){
        for i in note.pages.indices {
            if let j=note.pages[i].items.firstIndex(where:{$0.id==b.id}){
                note.pages[i].items[j]=b;return
            }
        }
    }
    func modify(_ f:(inout Block)->Void){
        if var b=selected {f(&b);replace(b)}
    }
    func removeBlock(_ id:UUID){
        active=nil
        for i in note.pages.indices where note.pages[i].items.contains(where:{$0.id==id}){
            note.pages[i].items.removeAll{$0.id==id}
        }
    }
    func selectBlock(_ i:Int,_ point:CGPoint){
        guard note.pages.indices.contains(i) else{return}
        let s=note.pages[i]
        if let hit=s.items.last(where:{CGRect(origin:$0.origin,size:CGSize(width:$0.width,height:$0.h)).contains(point)}){active=hit.id;return}
        if let old=selected,old.text.isEmpty,old.image==nil {removeBlock(old.id)}
        let x=max(16,min(680,point.x))
        let b=Block(origin:CGPoint(x:x,y:max(34,point.y-15)),color:color,width:776-x)
        note.pages[i].items.append(b);active=b.id
    }
    func photo(){
        let panel=NSOpenPanel();panel.allowedContentTypes=[.image]
        guard panel.runModal() == .OK,let url=panel.url,let data=try? Data(contentsOf:url),let img=NSImage(data:data),img.size.width>0 else{return}
        let ratio=img.size.height/img.size.width
        let b=Block(origin:CGPoint(x:54,y:65),width:min(440,480/max(0.01,ratio)),image:data,ratio:ratio)
        note.pages[index].items.append(b);switchTo(.type);active=b.id;position=index
    }
    var palette:some View {
        HStack(spacing:7){
            ForEach(colors.indices,id:\.self){ i in
                Button{color=i;modify{$0.color=i}}label:{
                    Circle().fill(Color(nsColor:colors[i])).frame(width:17,height:17).padding(3)
                        .overlay(Circle().stroke((selected?.color ?? color)==i ? Color.gray : .clear))
                }.buttonStyle(.plain)
            }
        }
    }
    var settings:some View {
        HStack(spacing:13){
            if mode == .type {
                if let b=selected {
                    if b.image == nil {
                        palette;Divider()
                        Menu("\(Int(b.size)) pt"){
                            ForEach([14,16,18,20,24,28,32,40,48,60],id:\.self){sz in Button("\(sz) pt"){modify{$0.size=Double(sz)}}}
                        }.fixedSize()
                        icon("bold","粗体"){modify{$0.bold.toggle()}}.foregroundStyle(b.bold ? accent : Color.primary)
                        icon("underline","下划线"){modify{$0.underline.toggle()}}.foregroundStyle(b.underline ? accent : Color.primary)
                        icon("checklist","添加待办"){modify{$0.text += ($0.text.isEmpty ? "" : "\n")+"☐ "}}
                    }else if b.markup==true {
                        Button("编辑 Markdown / LaTeX"){beginMarkup(b.text,b)}
                        Button("切换钢笔"){switchTo(.pen)}
                    }else{Text("拖动左上角移动图片，拖动右下角缩放")}
                    Button("完成"){active=nil}
                }else{Text("点击纸面输入文字，或点击已有文字和图片进行编辑。")}
            }else if mode == .select {Text("拖出矩形框选笔迹，然后在框内拖动，或按 Delete 删除。")}
            else if mode == .read {Text("连续阅读   ·   ⌘F 查找文档文字")}
            else if mode == .erase {Text("按住笔侧键或所设修饰键拖动可临时擦除整笔")}
            else {
                palette;Divider()
                Capsule().fill(Color(nsColor:colors[color]).opacity(mode == .mark ? opacity : 1)).frame(width:52,height:min(24,thickness*(mode == .mark ? 6 : 1)))
                Slider(value:$thickness,in:1...10).frame(width:110)
                Text(String(format:"%.1f pt",thickness*(mode == .mark ? 6 : 1))).monospacedDigit()
                HoverNibControl()
                if mode == .pen {PressureControl()}
                if mode == .mark {Text("不透明度");Slider(value:$opacity,in:0.1...0.85).frame(width:90);Text("\(Int(opacity*100))%")}
            }
            Spacer()
            if !sheet.hasSource {
                Menu("纸张 · "+(sheet.pattern ?? (sheet.ruled ? "横线" : "空白"))){
                    ForEach(["空白","横线","方格","点阵"],id:\.self){name in
                        Button(name){note.pages[index].pattern=name;note.pages[index].ruled=name=="横线"}
                    }
                }.fixedSize()
            }
        }.font(.callout).frame(height:32).padding(.horizontal,18).padding(.vertical,4).background(Color(white:0.98))
    }
    func find(_ forward:Bool){
        let term=search.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !term.isEmpty else{return}
        matches=note.pages.indices.filter{i in
            let s=note.pages[i]
            return s.text.localizedCaseInsensitiveContains(term) || s.page.flatMap{doc?.page(at:$0)?.string}?.localizedCaseInsensitiveContains(term)==true
        }
        let next=forward ? matches.first{$0>index} ?? matches.first : matches.last{$0<index} ?? matches.last
        if let next{go(next)}
    }
    var findBar:some View {
        HStack{
            TextField("输入关键词，按回车搜索",text:$search).textFieldStyle(.roundedBorder).onSubmit{find(true)}
            Text("\(matches.count) 个匹配页")
            Button("上一处"){find(false)};Button("下一处"){find(true)}
            Button("关闭"){finding=false}
        }.padding(10)
    }
}
