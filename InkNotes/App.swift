import SwiftUI
import PDFKit

@main struct InkApp:App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    var body:some Scene {
        Window("墨页",id:"main"){
            Home(lib:delegate.lib).frame(minWidth:890,minHeight:590)
                .preferredColorScheme(.light)
                .onAppear{delegate.lib.syncNow();delegate.lib.refreshIndex()}
                .onOpenURL{url in
                    if url.isFileURL,["html","htm","pdf"].contains(url.pathExtension.lowercased()){
                        delegate.lib.loadFile(url,"");return
                    }
                    guard url.scheme=="inknotes",url.host=="note",let id=UUID(uuidString:url.lastPathComponent),delegate.lib.db.live.contains(where:{$0.id==id}) else{return}
                    delegate.lib.history=[];delegate.lib.current=id
                }
                .onReceive(Timer.publish(every:30,on:.main,in:.common).autoconnect()){_ in delegate.lib.syncNow()}
                .onReceive(NotificationCenter.default.publisher(for:NSWindow.willCloseNotification)){ event in
                    if (event.object as? NSWindow)?.title == "墨页" {delegate.lib.save()}
                }
        }.defaultSize(width:1150,height:780)
        .commands {
            CommandGroup(replacing:.newItem){
                Button("新建笔记"){ delegate.lib.add(Note()) }.keyboardShortcut("n")
                Button("导入 PDF、HTML 或笔记"){ delegate.lib.load("") }.keyboardShortcut("o")
                Button("保存"){PencilButton.shared.noteSave();if !PencilButton.shared.captureSave {delegate.lib.save()}}.keyboardShortcut("s")
            }
        }
    }
}
final class Delegate:NSObject,NSApplicationDelegate {
    let lib=Library()
    func applicationDidFinishLaunching(_ n:Notification){NSApp.activate(ignoringOtherApps:true)}
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {true}
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        lib.save()
        if lib.dirty && !lib.blocked {return .terminateCancel}
        if lib.backupJob != nil {lib.backup()}
        return .terminateNow
    }
}
struct Home:View {
    @ObservedObject var lib:Library
    @LocalState var section="全部笔记"
    @LocalState var query=""
    @LocalState var folderName=""
    @LocalState var creating=false
    @LocalState var dragging=false
    @AppStorage("onePlusDirect") var onePlusDirect=true
    @AppStorage("showHoverNib") var showHoverNib=true
    @AppStorage("disableHoldErase") var disableHoldErase=true
    @LocalState var grid=true
    @LocalState var arxiv=false
    @LocalState var clipping=false
    @LocalState var webInput:URL?
    @LocalState var newest=true
    var folder:String {section.hasPrefix("/") ? String(section.dropFirst()) : ""}
    var visible:[Note] {
        lib.db.notes.filter { n in
            let match = section=="回收站" ? n.deleted : !n.deleted && (section=="全部笔记" || section=="收藏" && n.star || section=="PDF 文档" && n.pdf != nil || section=="网页笔记" && n.webSource != nil || section=="/"+n.folder)
            return match && (query.isEmpty || n.name.localizedCaseInsensitiveContains(query) || n.webLinks.contains{$0.absoluteString.localizedCaseInsensitiveContains(query)} || n.research?.localizedCaseInsensitiveContains(query)==true || n.pages.contains{$0.text.localizedCaseInsensitiveContains(query)})
        }.sorted{newest ? $0.modified > $1.modified : $0.name.localizedStandardCompare($1.name) == .orderedAscending}
    }
    func row(_ key:String,_ icon:String)->some View {
        Button {section=key;query=""} label:{
            HStack(spacing:12){
                Image(systemName:icon).frame(width:20)
                Text(key.hasPrefix("/") ? String(key.dropFirst()) : key).lineLimit(1)
                Spacer()
            }.padding(.vertical,8).padding(.horizontal,11).contentShape(Rectangle())
                .background(section==key ? accent.opacity(0.12) : .clear,in:RoundedRectangle(cornerRadius:11))
                .foregroundStyle(section==key ? accent : Color.primary)
        }.buttonStyle(.plain)
    }
    var sidebar:some View {
        VStack(alignment:.leading,spacing:4){
            Label("墨页",systemImage:"pencil.and.scribble").font(.title.bold()).foregroundStyle(accent).padding(14)
            TranslationQueue(lib:lib,manager:lib.translations)
            Button{arxiv=true}label:{Label("导入 arXiv",systemImage:"doc.text.magnifyingglass").padding(10)}.buttonStyle(.plain).keyboardShortcut("i",modifiers:[.command,.shift])
            Button{webInput=nil;clipping=true}label:{Label("导入网址或 HTML",systemImage:"globe").padding(10)}.buttonStyle(.plain).keyboardShortcut("k",modifiers:[.command,.shift])
            row("全部笔记","doc.text");row("收藏","star");row("PDF 文档","doc.richtext");row("网页笔记","globe");row("回收站","trash")
            Button{lib.showingMap=true}label:{Label("思维导图",systemImage:"point.3.connected.trianglepath.dotted").padding(10)}.buttonStyle(.plain)
            Menu("Obsidian 索引"){
                Button("连接实时索引…"){lib.chooseLiveIndex()}
                if !lib.indexFile.isEmpty{
                    Button("显示索引文件"){NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:lib.indexFile)])}
                    Button("断开实时索引"){lib.indexFile="";UserDefaults.standard.removeObject(forKey:"indexFile")}
                }
                Divider()
                Button("导入 Markdown 库…"){lib.importVault()};Button("导出 Markdown 库与 PDF…"){lib.exportIndex(false)}}.padding(.horizontal,6)
            Divider().padding(.vertical,10)
            HStack{
                Text("文件夹").foregroundStyle(.secondary); Spacer()
                Button{creating=true}label:{Image(systemName:"plus")}.buttonStyle(.plain)
            }.padding(.horizontal,12)
            ScrollView {ForEach(lib.db.folders,id:\.self){row("/"+$0,"folder")}}
            Menu("笔侧键 · "+lib.eraserModifier){
                Toggle("显示悬停笔尖",isOn:$showHoverNib)
                Toggle("笔尖长按 0.48 秒擦除",isOn:Binding(get:{!disableHoldErase},set:{disableHoldErase = !$0}))
                Toggle("OnePlus Pencil 侧键直连",isOn:$onePlusDirect)
                Text("直连仅接收笔的按键报告，可能需要输入监控权限")
                Divider()
                Text("右键、中键和笔尾可直接擦除")
                ForEach(["Option","Shift","Control"],id:\.self){key in
                    Button("按住 "+key+" 临时擦除"){lib.eraserModifier=key;UserDefaults.standard.set(key,forKey:"eraserModifier")}
                }
            }.padding(.horizontal,6)
            Menu {
                Button("Google Drive 双向同步…"){lib.chooseSync()}
                if !lib.syncPath.isEmpty {
                    Text(lib.syncPath);Button("立即同步"){lib.syncNow()}
                    Button("停止同步"){lib.syncPath="";UserDefaults.standard.removeObject(forKey:"syncPath")}
                }
                Divider()
                Button("选择自动备份文件夹…"){lib.choose()}
                if !lib.destination.isEmpty {
                    Text(lib.destination)
                    Button("立即备份"){lib.backup()}
                    Button("停用自动备份"){lib.destination="";UserDefaults.standard.removeObject(forKey:"backup")}
                }
                Button("导出全部笔记…"){lib.export(nil)}
                Button("导入备份…"){lib.load("")}
            } label:{Label("同步与备份",systemImage:"icloud.and.arrow.up")}.padding(6)
            if !lib.syncPath.isEmpty {Text(lib.syncStatus).font(.caption).foregroundStyle(.secondary).padding(.horizontal,10)}
            Text(lib.status).font(.caption).foregroundStyle(.secondary).padding(.horizontal,10)
        }.padding(14).frame(width:208).background(Color(white:0.97))
    }
    func card(_ n:Note)->some View {
        Button {lib.current=n.id} label:{
            VStack(alignment:.leading,spacing:10){
                if grid {
                    Preview(sheet:n.pages[0],data:n.pdf)
                        .frame(maxWidth:.infinity).frame(height:176).clipped()
                        .background(.white).clipShape(RoundedRectangle(cornerRadius:12))
                        .overlay(RoundedRectangle(cornerRadius:12).stroke(.black.opacity(0.08)))
                }
                HStack{
                    if n.star {Image(systemName:"star.fill").foregroundStyle(.orange)}
                    Text(n.name).font(.headline).lineLimit(1);Spacer()
                    if n.webSource != nil {Text("网页").font(.caption.bold()).foregroundStyle(accent)}
                    if n.pdf != nil {Text("PDF").font(.caption.bold()).foregroundStyle(accent)}
                    if n.deleted {Button("恢复"){edit(n){$0.deleted=false}}}
                }
                Text("\(n.modified.formatted(date:.abbreviated,time:.omitted))   ·   \(n.pages.count) 页   \(n.folder)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if !grid {Divider()}
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).contextMenu {
            if n.deleted {Button("恢复"){edit(n){$0.deleted=false}}}
            else {
                Button(n.star ? "取消收藏" : "收藏"){edit(n){$0.star.toggle()}}
                Button(n.isMap==true ? "打开这张导图" : "以这篇笔记建立导图"){
                    edit(n){$0.isMap=true};lib.mapID=n.id;lib.showingMap=true
                }
                Membership(lib:lib,id:n.id)
                Menu("移动到"){
                    Button("未分类"){edit(n){$0.folder=""}}
                    ForEach(lib.db.folders,id:\.self){f in Button(f){edit(n){$0.folder=f}}}
                }
                Button("导出 PDF…"){lib.export(n,pdf:true)}
                Button("导出可编辑笔记…"){lib.export(n)}
                Button("移入回收站",role:.destructive){edit(n){$0.deleted=true}}
            }
        }
    }
    func edit(_ n:Note,_ change:(inout Note)->Void){
        if let i=lib.db.notes.firstIndex(where:{$0.id==n.id}){change(&lib.db.notes[i]);lib.db.notes[i].modified=Date();lib.changed()}
    }
    var library:some View {
        HStack(spacing:0){
            sidebar; Divider()
            VStack(spacing:20){
                HStack {
                    Text(folder.isEmpty ? section : folder).font(.largeTitle.bold()).lineLimit(1)
                    Spacer()
                    TextField("搜索标题和笔记文字",text:$query).textFieldStyle(.roundedBorder).frame(width:180)
                    Button{newest.toggle()}label:{Image(systemName:"arrow.up.arrow.down")}.help(newest ? "按标题排序" : "按修改时间排序")
                    Button{grid.toggle()}label:{Image(systemName:grid ? "list.bullet" : "square.grid.2x2")}
                    Menu {
                        Button("本地 PDF…"){lib.load(folder,[.pdf])}
                        Button("本地 HTML / HTM…"){lib.load(folder,[.html])}
                        Button("网址…"){webInput=nil;clipping=true}
                        Button("arXiv 论文…"){arxiv=true}
                        Divider()
                        Button("其他文件或笔记备份…"){lib.load(folder)}
                    }label:{Label("导入",systemImage:"square.and.arrow.down")}.fixedSize()
                }
                if section != "回收站" && query.isEmpty {
                    HStack(spacing:12) {
                        ForEach(["空白","横线","方格","点阵"],id:\.self){name in
                            Button {
                                var s=Sheet();s.pattern=name;s.ruled=name=="横线"
                                lib.add(Note(folder:folder,star:section=="收藏",pages:[s]))
                            }label:{
                                HStack(spacing:8){
                                    Image(systemName:["空白":"doc","横线":"text.justify","方格":"square.grid.3x3","点阵":"circle.grid.3x3"][name] ?? "doc").foregroundStyle(accent).font(.title3)
                                    Text(name)
                                }.frame(maxWidth:.infinity).frame(height:48).background(Color(white:0.958),in:RoundedRectangle(cornerRadius:13))
                            }.buttonStyle(.plain)
                        }
                        Button {lib.load(folder,[.pdf])}label:{
                            Label("PDF",systemImage:"doc.badge.plus").font(.headline).foregroundStyle(.white).frame(maxWidth:.infinity).frame(height:48).background(accent,in:RoundedRectangle(cornerRadius:13))
                        }.buttonStyle(.plain).help("导入本地 PDF")
                        Button {lib.load(folder,[.html])}label:{
                            Label("HTML",systemImage:"doc.text").font(.headline).frame(maxWidth:.infinity).frame(height:48).background(accent.opacity(0.12),in:RoundedRectangle(cornerRadius:13))
                        }.buttonStyle(.plain).foregroundStyle(accent).help("导入本地 HTML / HTM")
                        Button {webInput=nil;clipping=true}label:{
                            Label("网址",systemImage:"globe").font(.headline).frame(maxWidth:.infinity).frame(height:48).background(accent.opacity(0.12),in:RoundedRectangle(cornerRadius:13))
                        }.buttonStyle(.plain).foregroundStyle(accent)
                    }
                }
                if visible.isEmpty {
                    Spacer()
                    VStack(spacing:16){
                        Image(systemName:"doc.on.doc").font(.system(size:44)).foregroundStyle(accent)
                        Text(query.isEmpty ? "这里还没有笔记" : "没有匹配的笔记").font(.title2.bold())
                        if query.isEmpty && section=="全部笔记"{
                            Text("拖入 PDF、HTML 文件或网页链接，或在上方选择纸张。").foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                } else {
                    ScrollView {
                        LazyVGrid(columns:grid ? [GridItem(.adaptive(minimum:175,maximum:260),spacing:20)] : [GridItem(.flexible())],spacing:22){
                            ForEach(visible){card($0)}
                        }.padding(.bottom,72)
                    }
                }
            }.padding(28).frame(maxWidth:.infinity,maxHeight:.infinity)
            .overlay(alignment:.bottomTrailing){
                Button{lib.add(Note(folder:folder,star:section=="收藏"))}label:{
                    Image(systemName:"square.and.pencil").font(.title).foregroundStyle(.white).frame(width:56,height:56).background(accent,in:Circle()).shadow(color:accent.opacity(0.3),radius:8,y:4)
                }.buttonStyle(.plain).padding(26).help("新建笔记 ⌘N")
            }
        }.background(Color(white:0.993))
        .overlay{if dragging{RoundedRectangle(cornerRadius:16).stroke(accent,lineWidth:4).padding(4).allowsHitTesting(false)}}
        .dropDestination(for:URL.self){urls,_ in
            let files=urls.filter{$0.isFileURL && ["pdf","html","htm","json","txt","md","xmind"].contains($0.pathExtension.lowercased())}
            for url in files {lib.loadFile(url,folder)}
            if let url=urls.compactMap({WebClip.source($0.absoluteString)}).first {webInput=url;clipping=true;return true}
            return !files.isEmpty
        }isTargeted:{dragging=$0}
    }
    var body:some View {
        Group {
            if lib.blocked {Text(lib.problem ?? "笔记库读取失败，请检查本地文件。")}
            else if let id=lib.current,let i=lib.db.notes.firstIndex(where:{$0.id==id}){
                Editor(lib:lib,note:Binding(get:{lib.db.notes.first{$0.id==id} ?? Note()},set:{n in
                    if let j=lib.db.notes.firstIndex(where:{$0.id==id}) {lib.db.notes[j]=n;lib.db.notes[j].modified=Date();lib.changed()}
                }),initial:lib.db.notes[i]).id(id)
            } else if lib.showingMap {MindMap(lib:lib,open:$lib.showingMap)} else {library}
        }.tint(accent)
        .sheet(isPresented:$clipping){WebClipView(lib:lib,folder:folder,initialURL:webInput)}
        .sheet(isPresented:$arxiv){ImportPaper(lib:lib,folder:folder)}
        .alert("新建文件夹",isPresented:$creating){
            TextField("名称",text:$folderName)
            Button("取消",role:.cancel){}
            Button("创建"){
                let f=folderName.trimmingCharacters(in:.whitespacesAndNewlines)
                if !f.isEmpty && !lib.db.folders.contains(f){lib.db.folders.append(f);lib.changed();section="/"+f}
                folderName=""
            }
        }
        .alert("墨页",isPresented:Binding(get:{lib.problem != nil},set:{if !$0{lib.problem=nil}})){
            Button("知道了"){}
        }message:{Text(lib.problem ?? "")}
    }
}
struct Preview:View {
    let sheet:Sheet
    @LocalState var document:PDFDocument?
    init(sheet:Sheet,data:Data?){
        self.sheet=sheet
        _document=State(initialValue:data.flatMap{PDFDocument(data:$0)})
    }
    var body:some View {
        GeometryReader {g in
            let page=sheet.background(document)
            Paper(sheet:sheet,page:page).frame(width:g.size.width,height:g.size.width*height(page)/800).allowsHitTesting(false)
        }
    }
}
