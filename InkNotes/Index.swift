import SwiftUI
import UniformTypeIdentifiers

extension Note {
    var wiki:[String]{
        let source=(pages.map(\.text).joined(separator:"\n")+"\n"+(research ?? "")) as NSString
        let regex=try! NSRegularExpression(pattern:#"\[\[([^\]\n|#]+)(?:[^\]\n]*)\]\]"#)
        return regex.matches(in:source as String,range:NSRange(location:0,length:source.length)).map {
            var s=source.substring(with:$0.range(at:1)).trimmingCharacters(in:.whitespaces)
            if s.lowercased().hasSuffix(".md"){s=String(s.dropLast(3))}
            return s
        }
    }
}
extension Archive {
    var live:[Note]{notes.filter{!$0.deleted}}
    func resolve(_ title:String)->Note?{
        live.first{$0.name.caseInsensitiveCompare(title) == .orderedSame || ($0.folder+"/"+$0.name).caseInsensitiveCompare(title) == .orderedSame} ?? live.first{$0.formerNames?.contains(title)==true}
    }
    func targets(_ n:Note)->[Note]{
        let ids=Set((n.links ?? [])+n.wiki.compactMap{resolve($0)?.id})
        return live.filter{ids.contains($0.id)}
    }
    func inbound(_ n:Note)->[Note]{live.filter{targets($0).contains(where:{$0.id==n.id})}}
    func allowedParent(_ id:UUID,_ parent:UUID)->Bool{
        var check:UUID?=parent,seen=Set([id])
        while let p=check {
            if !seen.insert(p).inserted{return false}
            check=notes.first{$0.id==p}?.parent
        }
        return true
    }
    func children(_ id:UUID?)->[Note]{
        live.filter{n in
            guard let p=n.parent,live.contains(where:{$0.id==p}),allowedParent(n.id,p) else{return id==nil}
            return p==id
        }.sorted{$0.name.localizedStandardCompare($1.name) == .orderedAscending}
    }
    func vault(_ dest:URL)throws {
        let fm=FileManager.default
        try fm.createDirectory(at:dest,withIntermediateDirectories:true)
        var names=[UUID:String](),used=Set(["墨页索引"])
        for n in live {
            let safe=n.name.components(separatedBy:CharacterSet(charactersIn:"/\\:*?\"<>|#[]^\n\r")).joined(separator:" ").trimmingCharacters(in:CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:".")))
            var name=String(safe.prefix(60))
            if name.isEmpty{name="笔记"}
            if !used.insert(name.lowercased()).inserted {name+=" "+n.id.uuidString.prefix(8);used.insert(name.lowercased())}
            names[n.id]=name
        }
        var index="# 墨页索引\n\n"
        func list(_ parent:UUID?,_ depth:Int){
            for n in children(parent){
                index+=String(repeating:"  ",count:depth)+"- [["+names[n.id]!+"]]\n"
                list(n.id,depth+1)
            }
        }
        list(nil,0)
        for n in live {
            let name=names[n.id]!
            var md="# "+n.name+"\n\n"
            for source in n.webLinks where source.scheme != "inkhtml" {md+="[打开原网页](<"+source.absoluteString+">)\n\n"}
            if let p=n.parent,let title=names[p]{md+="上级 · [["+title+"]]\n\n"}
            for (i,s) in n.pages.enumerated() where !s.text.isEmpty{md+="## 第 \(i+1) 页\n\n"+s.text+"\n\n"}
            if let text=n.research{md+="## 研读记录\n\n"+text+"\n\n"}
            let links=targets(n)+children(n.id)
            if !links.isEmpty {md+="## 关联笔记\n"+links.map{"- [["+names[$0.id]!+"]]"}.joined(separator:"\n")+"\n\n"}
            if n.hasSource || n.pages.contains(where:{!$0.strokes.isEmpty || $0.items.contains(where:{$0.image != nil})}){
                md+="![["+name+".pdf]]\n"
                try renderPDF(n).write(to:dest.appendingPathComponent(name+".pdf"),options:.atomic)
            }
            try md.write(to:dest.appendingPathComponent(name+".md"),atomically:true,encoding:.utf8)
        }
        try index.write(to:dest.appendingPathComponent("墨页索引.md"),atomically:true,encoding:.utf8)
    }
}
struct Topic:Codable {
    struct Children:Codable{var attached:[Topic]?;var detached:[Topic]?}
    var id:String?=UUID().uuidString
    var title:String?
    var children:Children?
    var structureClass:String?="org.xmind.ui.logic.right"
    var branch:[Topic]{(children?.attached ?? [])+(children?.detached ?? [])}
    init(_ name:String,_ group:[Topic]){
        title=name
        if !group.isEmpty {children=Children(attached:group)}
    }
}
struct Relation:Codable{
    var id:String?=UUID().uuidString
    var end1Id:String
    var end2Id:String
    var title:String?="关联"
}
struct MapSheet:Codable {
    var id:String?=UUID().uuidString
    var title:String?
    var rootTopic:Topic
    var relationships:[Relation]?
}
func zipCommand(_ tool:String,_ args:[String],dir:URL)throws->Data{
    let task=Process(),pipe=Pipe()
    task.executableURL=URL(fileURLWithPath:"/usr/bin/"+tool);task.arguments=args
    task.currentDirectoryURL=dir;task.standardOutput=pipe
    try task.run()
    var bytes=Data()
    while let part=try pipe.fileHandleForReading.read(upToCount:65536),!part.isEmpty{
        bytes.append(part)
        if bytes.count>16*1024*1024{task.terminate();throw Problem("导图数据超过 16 MB。")}
    }
    task.waitUntilExit()
    guard task.terminationStatus==0 else{throw Problem("无法处理导图。请使用包含 content.json 的新版 XMind 文件。")}
    return bytes
}
extension Archive {
    func xmind(_ url:URL)throws{
        func topic(_ n:Note)->Topic{var item=Topic(n.name,children(n.id).map(topic));item.id=n.id.uuidString;return item}
        let root=Topic("墨页笔记",children(nil).map(topic))
        let links=live.flatMap{n in targets(n).map{Relation(end1Id:n.id.uuidString,end2Id:$0.id.uuidString)}}
        let sheet=MapSheet(title:"笔记导图",rootTopic:root,relationships:links)
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:dir)}
        try JSONEncoder().encode([sheet]).write(to:dir.appendingPathComponent("content.json"))
        try JSONSerialization.data(withJSONObject:["creator":["name":"InkNotes","version":"0.3"],"activeSheetId":sheet.id!]).write(to:dir.appendingPathComponent("metadata.json"))
        try Data(#"{"file-entries":{"content.json":{},"metadata.json":{}}}"#.utf8).write(to:dir.appendingPathComponent("manifest.json"))
        _=try zipCommand("zip",["-q","map.zip","content.json","metadata.json","manifest.json"],dir:dir)
        try Data(contentsOf:dir.appendingPathComponent("map.zip")).write(to:url,options:.atomic)
    }
    mutating func readMap(_ url:URL)throws{
        let data=try zipCommand("unzip",["-p",url.path,"content.json"],dir:url.deletingLastPathComponent())
        let sheets=try JSONDecoder().decode([MapSheet].self,from:data)
        var fresh=[Note](),lookup=[String:UUID]()
        func add(_ t:Topic,_ p:UUID?)throws{
            guard fresh.count<3000 else{throw Problem("导图超过 3000 个主题。")}
            var n=Note(title:t.title ?? "新主题");n.parent=p;fresh.append(n);if let id=t.id{lookup[id]=n.id}
            for item in t.branch{try add(item,n.id)}
        }
        for s in sheets{
            if s.rootTopic.title=="墨页笔记"{for t in s.rootTopic.branch{try add(t,nil)}}
            else {try add(s.rootTopic,nil)}
        }
        for r in sheets.flatMap({$0.relationships ?? []}){
            guard let from=lookup[r.end1Id],let dest=lookup[r.end2Id],let i=fresh.firstIndex(where:{$0.id==from}) else{continue}
            fresh[i].links=(fresh[i].links ?? [])+[dest]
        }
        let identity="xmind:"+url.standardizedFileURL.path
        var root=notes.first{$0.originKey==identity} ?? Note(title:url.deletingPathExtension().lastPathComponent)
        root.isMap=true;root.originKey=identity
        if !notes.contains(where:{$0.id==root.id}) {notes.append(root)}
        var mapped=[UUID:UUID]()
        for var n in fresh {
            let original=lookup.first{$0.value==n.id}?.key ?? n.id.uuidString
            let key=identity+"#"+original
            if let match=notes.first(where:{$0.id.uuidString==original || $0.originKey==key}){mapped[n.id]=match.id}
            else{n.originKey=key;n.parent=nil;n.links=nil;notes.append(n);mapped[n.id]=n.id}
        }
        for n in fresh{
            guard let id=mapped[n.id],let i=notes.firstIndex(where:{$0.id==id}) else{continue}
            _=join(id,root.id,n.parent.flatMap{mapped[$0]})
            let refs=(n.links ?? []).compactMap{mapped[$0]}
            if !refs.isEmpty {notes[i].links=Array(Set((notes[i].links ?? [])+refs))}
        }
    }
}
extension Library {
    func exportIndex(_ map:Bool){
        do {
            if map {
                let panel=NSSavePanel();panel.nameFieldStringValue="笔记导图.xmind"
                if panel.runModal() == .OK,let url=panel.url {try db.project(mapID).xmind(url)}
            }else{
                let panel=NSOpenPanel();panel.canChooseFiles=false;panel.canChooseDirectories=true;panel.canCreateDirectories=true
                panel.message="在所选位置创建独立的 Obsidian 库，包含 Markdown 索引和带批注 PDF。"
                if panel.runModal() == .OK,let url=panel.url {
                    let dest=url.appendingPathComponent("墨页-"+UUID().uuidString.prefix(8))
                    try db.vault(dest);NSWorkspace.shared.activateFileViewerSelecting([dest])
                }
            }
        } catch {problem=error.localizedDescription}
    }
    func importVault(){
        let panel=NSOpenPanel();panel.canChooseFiles=false;panel.canChooseDirectories=true;panel.message="导入此目录的 Markdown 笔记及其双链，保留原文件。"
        guard panel.runModal() == .OK,let url=panel.url else{return}
        do{
            var incoming=[Note]()
            let files=FileManager.default.enumerator(at:url,includingPropertiesForKeys:[.isSymbolicLinkKey],options:[.skipsHiddenFiles,.skipsPackageDescendants])
            while let file=files?.nextObject() as? URL {
                guard file.pathExtension.lowercased()=="md",try file.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true else{continue}
                let body=try String(contentsOf:file,encoding:.utf8)
                let folder=String(file.deletingLastPathComponent().path.dropFirst(url.path.count+1))
                let key="md:"+file.standardizedFileURL.path
                if let i=db.notes.firstIndex(where:{$0.originKey==key}){
                    if db.notes[i].pages.first?.text != body && !db.notes[i].pages.contains(where:{$0.text==body}){
                        db.notes[i].pages.append(Sheet(text:body));db.notes[i].modified=Date()
                    }
                }else{
                    var n=Note(title:file.deletingPathExtension().lastPathComponent,folder:folder,pages:[Sheet(text:body)])
                    n.originKey=key;incoming.append(n)
                }
            }
            db.notes.insert(contentsOf:incoming,at:0)
            for n in incoming where !n.folder.isEmpty && !db.folders.contains(n.folder){db.folders.append(n.folder)}
            changed()
        }catch{problem=error.localizedDescription}
    }
}

extension Archive{
    func liveMarkdown()->String{
        let all=live
        let names=Dictionary(grouping:all,by:{$0.name.lowercased()})
        var incoming=[UUID:[Note]](),outgoing=[UUID:[Note]]()
        for n in all {
            let targets=targets(n)
            outgoing[n.id]=targets
            for t in targets{incoming[t.id,default:[]].append(n)}
        }
        func header(_ n:Note)->String{
            let safe=n.name.components(separatedBy:CharacterSet(charactersIn:"[]#|^\n\r")).joined(separator:" ")
            return safe+((names[n.name.lowercased()]?.count ?? 0)>1 ? " · "+n.id.uuidString.prefix(6) : "")
        }
        func jump(_ n:Note)->String {"[[#"+header(n)+"]]"}
        var text="# 墨页 · 笔记索引\n\n> 墨页自动维护此文件。点击标题链接跳转，在墨页中打开可编辑原稿。\n\n"
        let byID=Dictionary(uniqueKeysWithValues:all.map{($0.id,$0)})
        var tree=[UUID?:[Note]]()
        for n in all.sorted(by:{$0.name.localizedStandardCompare($1.name) == .orderedAscending}) {
            let p=n.parent.flatMap{byID[$0] != nil && allowedParent(n.id,$0) ? $0 : nil}
            tree[p,default:[]].append(n)
        }
        func branch(_ parent:UUID?,_ level:Int){
            for n in tree[parent] ?? []{
                text+=String(repeating:"  ",count:level)+"- "+jump(n)+"\n"
                branch(n.id,level+1)
            }
        }
        branch(nil,0)
        for map in maps{
            let view=project(map.id)
            text+="\n### 导图 · "+header(map)+"\n"
            func visit(_ id:UUID,_ depth:Int){
                for child in view.children(id) {
                    text+=String(repeating:"  ",count:depth)+"- "+jump(child)+"\n"
                    visit(child.id,depth+1)
                }
            }
            visit(map.id,0)
        }
        for n in all{
            text+="\n## "+header(n)+"\n\n[在墨页中打开](inknotes://note/"+n.id.uuidString+") · "+String(n.pages.count)+" 页\n\n"
            if let out=outgoing[n.id],!out.isEmpty{text+="链接到 · "+out.map(jump).joined(separator:" · ")+"\n\n"}
            if let back=incoming[n.id],!back.isEmpty{text+="反向链接 · "+back.map(jump).joined(separator:" · ")+"\n\n"}
        }
        return text
    }
}
extension Library {
    func chooseLiveIndex(){
        let panel=NSOpenPanel();panel.canChooseFiles=false;panel.canChooseDirectories=true;panel.canCreateDirectories=true
        panel.message="选择 Obsidian 库目录。墨页将在其中新建并持续更新一份 Markdown 索引，包含标题、层级和双向链接。"
        guard panel.runModal() == .OK,let dir=panel.url else{return}
        let file=dir.appendingPathComponent("墨页索引-"+UUID().uuidString.prefix(6)+".md")
        indexFile=file.path;UserDefaults.standard.set(indexFile,forKey:"indexFile")
        UserDefaults.standard.removeObject(forKey:"indexPrevious")
        refreshIndex()
    }
    func refreshIndex(){
        guard !indexFile.isEmpty,!blocked else{return}
        let url=URL(fileURLWithPath:indexFile)
        do{
            let old=UserDefaults.standard.string(forKey:"indexPrevious")
            let text=db.liveMarkdown()
            if FileManager.default.fileExists(atPath:indexFile){
                let actual=try String(contentsOf:url,encoding:.utf8)
                if actual==text{return}
                guard old==actual else{throw Problem("索引在外部被修改，为保留外部编辑已停止更新。请重新选择目录生成新索引。")}
            }
            try text.write(to:url,atomically:true,encoding:.utf8)
            UserDefaults.standard.set(text,forKey:"indexPrevious")
        }catch{problem=error.localizedDescription;indexFile="";UserDefaults.standard.removeObject(forKey:"indexFile")}
    }
}
