import Foundation
import AppKit
import CryptoKit

struct Revision:Codable {
    var note:Note
    var ancestors:[String]
    static func key(_ n:Note)throws->String{
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys,.withoutEscapingSlashes]
        return SHA256.hash(data:try encoder.encode(n)).map{String(format:"%02x",$0)}.joined()
    }
}
extension Archive{
    mutating func syncFolder(_ url:URL,editing:UUID?=nil)throws->Int{
        let fm=FileManager.default
        var exists:ObjCBool=false
        guard fm.fileExists(atPath:url.path,isDirectory:&exists),exists.boolValue else{throw Problem("同步文件夹不可用，请检查 Google Drive。")}
        let dir=url.appendingPathComponent("InkNotes Sync v1")
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        var history=versions ?? [:]
        var files=[UUID:[String:URL]]()
        for f in try fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:[.isSymbolicLinkKey]) where f.pathExtension=="inkrev" {
            let parts=f.deletingPathExtension().lastPathComponent.split(separator:"_")
            guard parts.count==2,let id=UUID(uuidString:String(parts[0])),parts[1].count==64,try f.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true else{continue}
            files[id,default:[:]][String(parts[1])]=f
        }
        var changes=0
        for id in Set(files.keys).union(notes.map(\.id)){
            let local=notes.first{$0.id==id}
            let key=id.uuidString
            var known=Set(history[key] ?? [])
            let group=files[id] ?? [:]
            let unseen=group.filter{!known.contains($0.key)}
            if id==editing && !unseen.isEmpty {continue}
            var candidates=[String:Revision]()
            if let n=local{
                let hash=try Revision.key(n)
                if !known.contains(hash) || group[hash]==nil {
                    let rev=Revision(note:n,ancestors:known.filter{$0 != hash}.sorted())
                    let dest=dir.appendingPathComponent(key+"_"+hash+".inkrev")
                    if !fm.fileExists(atPath:dest.path){try JSONEncoder().encode(rev).write(to:dest,options:.atomic)}
                    candidates[hash]=rev
                }
            }
            for (hash,f) in unseen {
                let rev=try JSONDecoder().decode(Revision.self,from:Data(contentsOf:f))
                guard rev.note.id==id,try Revision.key(rev.note)==hash else{throw Problem("同步文件校验失败，已保留本地数据。")}
                try rev.note.validate()
                candidates[hash]=rev
            }
            if candidates.isEmpty {continue}
            if let local {
                let h=try Revision.key(local)
                if candidates[h]==nil {candidates[h]=Revision(note:local,ancestors:known.filter{$0 != h}.sorted())}
            }
            let old=Set(candidates.values.flatMap(\.ancestors))
            let heads=candidates.keys.filter{!old.contains($0)}.sorted()
            guard let h=heads.first,let winner=candidates[h]?.note else{continue}
            if let i=notes.firstIndex(where:{$0.id==id}){
                if try Revision.key(notes[i]) != h {notes[i]=winner;changes+=1}
            }else{notes.append(winner);changes+=1}
            for other in heads.dropFirst(){
                var copy=candidates[other]!.note
                let bytes=Array(SHA256.hash(data:Data((key+other).utf8)))
                copy.id=bytes.withUnsafeBytes{$0.loadUnaligned(as:UUID.self)}
                if !notes.contains(where:{$0.id==copy.id}) {
                    copy.title=copy.name+" · 同步冲突副本";copy.deleted=false
                    notes.append(copy);changes+=1
                }
            }
            known.formUnion(old);known.formUnion(candidates.keys)
            history[key]=known.sorted()
        }
        for n in notes where !n.folder.isEmpty && !folders.contains(n.folder){folders.append(n.folder)}
        versions=history
        return changes
    }
}
extension Library {
    func chooseSync(){
        let panel=NSOpenPanel();panel.canChooseDirectories=true;panel.canChooseFiles=false;panel.canCreateDirectories=true
        panel.message="在 Google Drive 的「我的云端硬盘」选择专用私密文件夹。将同步全部笔记、回收站和历史版本，文件未加密。"
        panel.prompt="启用双向同步"
        guard panel.runModal() == .OK,let url=panel.url else{return}
        syncPath=url.path;UserDefaults.standard.set(syncPath,forKey:"syncPath");syncNow()
    }
    func syncNow(){
        guard !syncPath.isEmpty,!syncing,!blocked else{return}
        let path=syncPath,initial=db,stamp=generation,edit=current
        syncing=true;syncStatus="正在同步…"
        DispatchQueue.global(qos:.utility).async{
            let outcome=Result { () throws -> (Archive,Int) in
                var db=initial
                let count=try db.syncFolder(URL(fileURLWithPath:path),editing:edit)
                return (db,count)
            }
            DispatchQueue.main.async{
                self.syncing=false
                guard path==self.syncPath else{return}
                switch outcome{
                case .success(let (db,count)):
                    if stamp != self.generation || self.current != edit {self.syncStatus="有新修改，等待重试";return}
                    if count>0 || db.versions != self.db.versions {
                        self.db=db;self.changed();self.save()
                    }
                    self.syncStatus=edit == nil ? "目录同步完成 · 更新 \(count) 篇" : "返回笔记库后接收远端更新"
                case .failure(let error):self.syncStatus="同步失败 · "+error.localizedDescription
                }
            }
        }
    }
}
