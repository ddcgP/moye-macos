import SwiftUI
extension Archive {
    var maps:[Note]{live.filter{$0.isMap==true}}
    func project(_ map:UUID?)->Archive{
        guard let map else{return self}
        let key=map.uuidString
        var view=self
        view.notes=live.compactMap{n in
            guard n.id==map || n.membership?[key] != nil else{return nil}
            var item=n
            item.parent=n.id==map ? nil : n.membership?[key]
            item.links=targets(n).map(\.id)
            return item
        }
        return view
    }
    mutating func join(_ id:UUID,_ map:UUID?,_ parent:UUID?)->Bool{
        guard let i=notes.firstIndex(where:{$0.id==id}),id != map else{return false}
        let dest=parent ?? map
        if let p=dest,!project(map).allowedParent(id,p){return false}
        if let map{
            var m=notes[i].membership ?? [:];m[map.uuidString]=dest;notes[i].membership=m
        }else{notes[i].parent=dest}
        notes[i].modified=Date();return true
    }
    mutating func leave(_ id:UUID,_ map:UUID){
        let k=map.uuidString
        for i in notes.indices{
            if notes[i].id==id {notes[i].membership?[k]=nil}
            else if notes[i].membership?[k]==id {notes[i].membership?[k]=map}
        }
    }
}
struct Membership:View{
    @ObservedObject var lib:Library
    let id:UUID
    var body:some View{
        Menu("加入或移出导图"){
            if lib.db.maps.isEmpty{Text("先到思维导图中新建导图")}
            ForEach(lib.db.maps.filter{$0.id != id}){m in
                let on=lib.db.live.first{$0.id==id}?.membership?[m.id.uuidString] != nil
                Button((on ? "✓ " : "")+m.name){
                    if on{lib.db.leave(id,m.id)}else{_=lib.db.join(id,m.id,nil)}
                    lib.changed()
                }
            }
        }
    }
}

extension Library {
    func connectMap(_ title:String,member:UUID){
        let name=title.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty,let i=db.notes.firstIndex(where:{$0.id==member}) else{return}
        var root=db.maps.first{$0.name==name} ?? Note(title:name,isMap:true)
        guard root.id != member else{return}
        if !(root.links ?? []).contains(member){root.links=(root.links ?? [])+[member]}
        root.modified=Date()
        if let j=db.notes.firstIndex(where:{$0.id==root.id}){db.notes[j]=root}else{db.notes.append(root)}
        if db.notes[i].membership?[root.id.uuidString]==nil{_=db.join(member,root.id,nil)}
        if !(db.notes[i].links ?? []).contains(root.id){db.notes[i].links=(db.notes[i].links ?? [])+[root.id]}
        db.notes[i].modified=Date()
        changed()
    }
}
struct QuickMap:View{
    @ObservedObject var lib:Library
    let note:Note
    @LocalState var name=""
    @LocalState var show=false
    var body:some View{
        VStack(alignment:.leading,spacing:6){
            Button("新建导图并互链…"){name="";show=true}.buttonStyle(.borderedProminent)
            ForEach(Array(Set(note.wiki.filter{lib.db.resolve($0)==nil})).sorted(),id:\.self){title in
                Button{lib.connectMap(title,member:note.id)}label:{
                    Label("建图并互链 · "+title,systemImage:"point.3.connected.trianglepath.dotted").lineLimit(2)
                }.buttonStyle(.plain).foregroundStyle(accent)
            }
        }.alert("新建导图并互链",isPresented:$show){
            TextField("导图名称",text:$name)
            Button("取消",role:.cancel){}
            Button("加入并互链"){lib.connectMap(name,member:note.id)}.disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || name==note.name)
        }message:{Text("将当前笔记加入导图，并与中心笔记互相链接。同名导图会直接复用。")}
    }
}
