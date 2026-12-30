import SwiftUI
import PDFKit
import UniformTypeIdentifiers

let accent = Color(red:0.94,green:0.32,blue:0.20)
let colors:[NSColor] = [.black,.systemBlue,.systemRed,.systemGreen,.systemYellow]
struct Stroke: Codable, Equatable {
    var color:Int
    var size:Double
    var marker:Bool
    var opacity:Double? = nil
    var points:[CGPoint]
    var pressures:[Double]?=nil
}
struct Sheet: Codable, Identifiable {
    var id = UUID()
    var page:Int? = nil
    var text = ""
    var origin = CGPoint(x:48,y:52)
    var strokes:[Stroke] = []
    var marked = false
    var ruled = false
    var blocks:[Block]?
    var pattern:String?
    var translation:TranslatedPage?
    var web:WebLayer?
}
struct Note: Codable, Identifiable {
    var id = UUID()
    var title = ""
    var folder = ""
    var star = false
    var deleted = false
    var modified = Date()
    var pages = [Sheet()]
    var pdf:Data? = nil
    var parent:UUID?
    var links:[UUID]?
    var isMap:Bool?
    var membership:[String:UUID]?
    var originKey:String?
    var research:String?
    var html:[String:HTMLSource]?
    var formerNames:[String]?
    var name:String { title.isEmpty ? "无标题笔记" : title }
    func validate() throws {
        for (key,source) in html ?? [:] {
            guard key==source.id,UUID(uuidString:key) != nil else{throw Problem("HTML 来源编号无效。")}
        }
        for s in pages where s.web?.url?.scheme=="inkhtml" {
            guard let key=s.web?.url?.host,html?[key] != nil else{throw Problem("本地 HTML 原件缺失。")}
        }
        let doc = pdf.flatMap { PDFDocument(data:$0) }
        guard !pages.isEmpty, Set(pages.map(\.id)).count == pages.count,
            pages.allSatisfy({ s in
                (s.web.map { s.page==nil && $0.url != nil && $0.width>0 && $0.background() != nil } ?? true) &&
                (s.page.map { $0 >= 0 && $0 < (doc?.pageCount ?? 0) } ?? true) &&
                (s.blocks ?? []).allSatisfy { (1...200).contains($0.size) && (1...5000).contains($0.width) && $0.ratio>0 && $0.ratio<5000 } &&
                (s.strokes + (s.translation?.ink ?? [])).allSatisfy { colors.indices.contains($0.color) && $0.size > 0 && $0.size <= 100 && !$0.points.isEmpty }
            }) else { throw Problem("笔记数据不完整，无法导入。") }
    }
}
struct Archive:Codable {
    var version = 1
    var folders:[String]
    var notes:[Note]
    var versions:[String:[String]]?
    func checked() throws -> Self {
        guard version == 1, Set(notes.map(\.id)).count == notes.count else { throw Problem("备份版本不匹配或笔记编号重复。") }
        for note in notes { try note.validate() }
        return self
    }
}
struct Problem:LocalizedError {
    var errorDescription:String?
    init(_ s:String){errorDescription=s}
}
func makePDF(_ data:Data, _ title:String) throws -> Note {
    guard let doc = PDFDocument(data:data), !doc.isLocked, doc.pageCount > 0 else {throw Problem("无法读取 PDF，请先确认文件完整且已解锁。")}
    return Note(title:title,pages:(0..<doc.pageCount).map{ Sheet(page:$0) },pdf:data)
}
func writeArchive(_ archive:Archive,to url:URL) throws {
    try JSONEncoder().encode(archive).write(to:url,options:.atomic)
}
func readArchive(_ url:URL) throws -> Archive {
    try JSONDecoder().decode(Archive.self,from:Data(contentsOf:url)).checked()
}
final class Library:ObservableObject {
    @Published var db = Archive(folders:[],notes:[])
    @Published var current:UUID?
    let translations=Translations()
    var history=[UUID]()
    @Published var mapID:UUID?
    @Published var showingMap=false
    @Published var indexFile=UserDefaults.standard.string(forKey:"indexFile") ?? ""
    @Published var eraserModifier=UserDefaults.standard.string(forKey:"eraserModifier") ?? "Option"
    @Published var syncPath=UserDefaults.standard.string(forKey:"syncPath") ?? ""
    @Published var syncStatus="等待目录同步"
    var syncing=false
    var generation=0
    @Published var problem:String?
    @Published var status = "已保存在本机"
    @Published var destination = UserDefaults.standard.string(forKey:"backup") ?? ""
    let root:URL
    static let localRoot = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("InkNotes")
    // All library writes, including the final synchronous flush, share this queue.
    private let writes=DispatchQueue(label:"InkNotes.archive-writes",qos:.utility)
    var job:DispatchWorkItem?
    var backupJob:DispatchWorkItem?
    var dirty=false
    var blocked=false
    init(root:URL=Library.localRoot){
        self.root=root
        do {
            try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
            if FileManager.default.fileExists(atPath:file.path){db = try readArchive(file)}
        } catch { blocked=true; problem="读取失败，已暂停写入以保护原文件。"+error.localizedDescription }
    }
    var file:URL { root.appendingPathComponent("library.json") }
    func changed(){
        generation+=1
        dirty=true
        if status != "正在保存…" {status="正在保存…"}
        job?.cancel()
        let stamp=generation
        let item=DispatchWorkItem { [weak self] in
            guard let self,self.generation==stamp else{return}
            self.autosave()
        }
        job=item
        DispatchQueue.main.asyncAfter(deadline:.now()+0.45,execute:item)
    }
    private func autosave(){
        guard dirty,!blocked else{return}
        let snapshot=db,url=file,stamp=generation
        writes.async{[weak self] in
            let result=Result{try writeArchive(snapshot,to:url)}
            DispatchQueue.main.async{
                guard let self,self.generation==stamp,self.dirty else{return}
                self.didWrite(result)
            }
        }
    }
    func save(){
        guard dirty,!blocked else{return}
        job?.cancel()
        let snapshot=db,url=file
        let result=writes.sync{Result{try writeArchive(snapshot,to:url)}}
        didWrite(result)
    }
    private func didWrite(_ result:Result<Void,Error>){
        switch result {
        case .failure(let error):status="保存失败";problem=error.localizedDescription
        case .success:
            dirty=false
            refreshIndex()
            status="已保存在本机"
            if !destination.isEmpty {
                backupJob?.cancel()
                let item=DispatchWorkItem { [weak self] in self?.backup(background:true) }
                backupJob=item
                DispatchQueue.main.asyncAfter(deadline:.now()+4,execute:item)
            }
        }
    }
    func choose(){
        let panel=NSOpenPanel()
        panel.canChooseDirectories=true
        panel.canChooseFiles=false
        panel.canCreateDirectories=true
        panel.message="选择 Google Drive、百度网盘同步文件夹或本地文件夹。备份包含所有笔记及回收站，未加密。"
        guard panel.runModal() == .OK, let url=panel.url else{return}
        destination=url.path
        UserDefaults.standard.set(destination,forKey:"backup")
        backup()
    }
    func backup(background:Bool=false){
        guard !destination.isEmpty,!blocked else{return}
        let defaults=UserDefaults.standard
        let id=defaults.string(forKey:"device") ?? UUID().uuidString
        defaults.set(id,forKey:"device")
        let folder=destination,stamp=generation,snapshot=db
        let url=URL(fileURLWithPath:folder).appendingPathComponent("InkNotes-\(id.prefix(8)).json")
        let report:(Result<Void,Error>)->Void = { [weak self] result in
            guard let self,self.destination==folder else{return}
            switch result {
            case .success:if self.generation==stamp {self.status="已写入备份文件夹"}
            case .failure(let error):self.status="备份失败";self.problem=error.localizedDescription
            }
        }
        if background {
            writes.async{
                let result=Result{try writeArchive(snapshot,to:url)}
                DispatchQueue.main.async{report(result)}
            }
        } else {
            report(writes.sync{Result{try writeArchive(snapshot,to:url)}})
        }
    }
    func add(_ n:Note){db.notes.insert(n,at:0); current=n.id; changed()}
    func load(_ folder:String,_ types:[UTType]?=nil){
        let panel=NSOpenPanel()
        panel.allowedContentTypes=types ?? [.pdf,.html,.json,.plainText,UTType(filenameExtension:"xmind") ?? .data,UTType(filenameExtension:"md") ?? .plainText]
        guard panel.runModal() == .OK,let url=panel.url else{return}
        loadFile(url,folder)
    }
    func loadFile(_ url:URL,_ folder:String){
        do {
            let title=url.deletingPathExtension().lastPathComponent
            switch url.pathExtension.lowercased(){
            case "xmind":
                try db.readMap(url);mapID=db.maps.first{$0.originKey=="xmind:"+url.standardizedFileURL.path}?.id;changed()
            case "json":
                let archive=try readArchive(url)
                for f in archive.folders where !db.folders.contains(f){db.folders.append(f)}
                var remap=[UUID:UUID]()
                for n in archive.notes where db.notes.contains(where:{$0.id==n.id}){remap[n.id]=UUID()}
                for var n in archive.notes.reversed(){
                    if let new=remap[n.id] {n.id=new;n.title=n.name+" · 副本"}
                    n.parent=n.parent.map{remap[$0] ?? $0}
                    n.links=n.links?.map{remap[$0] ?? $0}
                    if let membership=n.membership{
                        var converted=[String:UUID]()
                        for (k,p) in membership{if let m=UUID(uuidString:k){converted[(remap[m] ?? m).uuidString]=remap[p] ?? p}}
                        n.membership=converted
                    }
                    db.notes.insert(n,at:0)
                }
                changed(); status="已导入 \(archive.notes.count) 篇"
            case "html","htm":importLocalHTML(url,folder:folder)
            case "pdf":
                var note=try makePDF(Data(contentsOf:url),title)
                note.folder=folder; add(note)
            default:
                add(Note(title:title,folder:folder,pages:[Sheet(text:try String(contentsOf:url,encoding:.utf8))]))
            }
        } catch {problem=error.localizedDescription}
    }
    func export(_ note:Note?,pdf:Bool=false){
        let panel=NSSavePanel()
        panel.allowedContentTypes=pdf ? [.pdf] : [.json]
        panel.nameFieldStringValue=(note?.name ?? "墨页备份")+(pdf ? ".pdf" : ".json")
        guard panel.runModal() == .OK,let url=panel.url else{return}
        do {
            if pdf,let n=note {try renderPDF(n).write(to:url,options:.atomic)}
            else {try writeArchive(note.map{Archive(folders:$0.folder.isEmpty ? [] : [$0.folder],notes:[$0])} ?? db,to:url)}
        } catch {problem=error.localizedDescription}
    }
}
func mergedPDF(_ note:Note,_ bytes:Data,after index:Int)throws->Note {
    guard let extra=PDFDocument(data:bytes),!extra.isLocked,extra.pageCount>0 else{throw Problem("无法插入，请确认 PDF 没有损坏或加密。")}
    var result=note
    let base=note.pdf.flatMap{PDFDocument(data:$0)} ?? PDFDocument()
    let offset=base.pageCount,count=extra.pageCount
    for i in 0..<count {
        guard let page=extra.page(at:i)?.copy() as? PDFPage else{throw Problem("无法复制 PDF 页面。")}
        base.insert(page,at:base.pageCount)
    }
    guard let data=base.dataRepresentation(),PDFDocument(data:data)?.pageCount==offset+count else{throw Problem("无法合并 PDF。")}
    result.pdf=data
    result.pages.insert(contentsOf:(0..<count).map{Sheet(page:offset+$0)},at:index+1)
    return result
}
