import SwiftUI
struct LinksPanel:View{
    @ObservedObject var lib:Library
    @Binding var note:Note
    @Binding var open:Bool
    @LocalState var filter=""
    func jump(_ n:Note){
        lib.history.append(note.id)
        lib.current=n.id
    }
    func entry(_ n:Note)->some View{
        HStack{
            Button{jump(n)}label:{Label(n.name,systemImage:"doc.text").lineLimit(1)}.buttonStyle(.plain)
            Spacer()
            if note.links?.contains(n.id)==true{
                Button{note.links?.removeAll{$0==n.id}}label:{Image(systemName:"link.badge.minus")}.buttonStyle(.plain).help("移除手动链接")
            }
        }.padding(.vertical,3)
    }
    var body:some View{
        let outgoing=lib.db.targets(note)
        let incoming=lib.db.inbound(note)
        VStack(alignment:.leading,spacing:12){
            HStack{Text("笔记关联").font(.headline);Spacer();Button{open=false}label:{Image(systemName:"xmark")}.buttonStyle(.plain)}
            Text("在正文输入 [[笔记名]] 或从下方添加链接。").font(.caption).foregroundStyle(.secondary)
            Membership(lib:lib,id:note.id)
            Menu("上级 · "+(lib.db.live.first{$0.id==note.parent}?.name ?? "根目录")){
                Button("根目录"){note.parent=nil}
                ForEach(lib.db.live.filter{lib.db.allowedParent(note.id,$0.id)}){n in Button(n.name){note.parent=n.id}}
            }
            ScrollView{
                VStack(alignment:.leading,spacing:11){
                    QuickMap(lib:lib,note:note)
                    Divider()
                    Text("所在导图").font(.headline)
                    ForEach(lib.db.maps.filter{m in m.id==note.id || note.membership?[m.id.uuidString] != nil}){m in
                        Button{lib.mapID=m.id;lib.showingMap=true;lib.history=[];lib.current=nil}label:{
                            Label("打开导图 · "+m.name,systemImage:"point.3.connected.trianglepath.dotted").lineLimit(1)
                        }.buttonStyle(.plain)
                    }
                    Text("链接到  \(outgoing.count)").foregroundStyle(accent)
                    ForEach(outgoing){entry($0)}
                    ForEach(Array(Set(note.wiki.filter{lib.db.resolve($0)==nil})).sorted(),id:\.self){s in
                        Button("＋ 创建「"+s+"」"){let n=Note(title:s);lib.history.append(note.id);lib.add(n)}
                    }
                    Divider()
                    Text("反向链接  \(incoming.count)").foregroundStyle(accent)
                    ForEach(incoming){entry($0)}
                    Divider()
                    TextField("搜索要关联的笔记",text:$filter).textFieldStyle(.roundedBorder)
                    ForEach(lib.db.live.filter{n in n.id != note.id && !outgoing.contains{$0.id==n.id} && (filter.isEmpty || n.name.localizedCaseInsensitiveContains(filter))}){n in
                        Button{note.links=(note.links ?? [])+[n.id]}label:{Label(n.name,systemImage:"plus.circle").lineLimit(1)}.buttonStyle(.plain)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
        }.padding(14).frame(width:270).background(Color(white:0.982))
    }
}
struct MapLayout {
    var points=[UUID:CGPoint]()
    var size=CGSize.zero
    var edges=[(CGPoint,CGPoint)]()
    var refs=[(CGPoint,CGPoint)]()
    var ids=[UUID]()
    init(_ db:Archive,_ folded:Set<UUID>){
        var row=0,depth=0,positions=[UUID:CGPoint](),lines=[(CGPoint,CGPoint)]()
        let live=db.live
        let ids=Set(live.map(\.id))
        var kids=[UUID?:[Note]]()
        for n in live.sorted(by:{$0.name.localizedStandardCompare($1.name) == .orderedAscending}){
            let parent=n.parent.flatMap{ids.contains($0) && db.allowedParent(n.id,$0) ? $0 : nil}
            kids[parent,default:[]].append(n)
        }
        func layout(_ id:UUID?,_ level:Int)->CGPoint{
            depth=max(depth,level)
            let next=id.map{folded.contains($0)} == true ? [] : kids[id] ?? []
            let children=next.map{layout($0.id,level+1)}
            let y:CGFloat
            if let first=children.first,let last=children.last {y=(first.y+last.y)/2}
            else {y=CGFloat(row*86+60);row+=1}
            let p=CGPoint(x:CGFloat(level*248+115),y:y)
            if let id {positions[id]=p}
            for child in children{lines.append((p,child))}
            return p
        }
        root=layout(nil,0)
        points=positions;edges=lines
        for n in live where positions[n.id] != nil {
            for other in db.targets(n) {
                if let b=positions[other.id],other.id != n.id {refs.append((positions[n.id]!,b))}
            }
        }
        size=CGSize(width:CGFloat(depth*248+430),height:CGFloat(row*86+50))
    }
    var root=CGPoint.zero
}
struct MindMap:View{
    @ObservedObject var lib:Library
    @Binding var open:Bool
    @LocalState var folded=Set<UUID>()
    @LocalState var scale=1.0
    @LocalState var refs=true
    @LocalState var target:UUID?
    @LocalState var creating=false
    @LocalState var title=""
    @LocalState var makingMap=false
    var graph:Archive{lib.db.project(lib.mapID)}
    func move(_ values:[String],_ parent:UUID?)->Bool{
        guard let text=values.first,let id=UUID(uuidString:text),let i=lib.db.notes.firstIndex(where:{$0.id==id}) else{return false}
        guard lib.db.join(lib.db.notes[i].id,lib.mapID,parent) else{return false}
        lib.changed()
        if let p=parent{folded.remove(p)}
        return true
    }
    func create(_ id:UUID?){target=id;title="";creating=true}
    func node(_ n:Note)->some View{
        HStack(spacing:6){
            Button{lib.current=n.id}label:{
                Text(n.name).font(.headline).lineLimit(2).frame(maxWidth:.infinity,alignment:.leading)
            }.buttonStyle(.plain).help(n.name)
            if graph.live.contains(where:{$0.parent==n.id}){
                Button{if !folded.insert(n.id).inserted{folded.remove(n.id)}}label:{Image(systemName:folded.contains(n.id) ? "chevron.right":"chevron.down")}.buttonStyle(.plain)
            }
            Button{create(n.id)}label:{Image(systemName:"plus.circle").foregroundStyle(accent)}.buttonStyle(.plain)
        }.padding(12).frame(width:184,height:54)
        .background(.white,in:RoundedRectangle(cornerRadius:13))
        .overlay(RoundedRectangle(cornerRadius:13).stroke(n.parent==nil ? accent : Color.gray.opacity(0.35)))
        .shadow(color:.black.opacity(0.04),radius:4,y:3)
        .contextMenu{
            Membership(lib:lib,id:n.id)
            Menu("把已有笔记放到这里"){
                ForEach(lib.db.live.filter{$0.id != n.id && $0.id != lib.mapID}){child in
                    Button(child.name){_=move([child.id.uuidString],n.id)}
                }
            }
        }
        .draggable(n.id.uuidString)
        .dropDestination(for:String.self){v,_ in return move(v,n.id)}
    }
    func drawing(_ m:MapLayout)->some View{
        ZStack(alignment:.topLeading){
            Canvas{ctx,_ in
                for (a,b) in m.edges{
                    var path=Path();path.move(to:a)
                    let mid=(a.x+b.x)/2
                    path.addCurve(to:b,control1:CGPoint(x:mid+30,y:a.y),control2:CGPoint(x:mid-30,y:b.y))
                    ctx.stroke(path,with:.color(accent.opacity(0.58)),lineWidth:2)
                }
                if refs{
                    for (a,b) in m.refs{
                        var path=Path()
                        if a.x==b.x {
                            let bend=min(185,58+abs(b.y-a.y)*0.3)
                            let start=CGPoint(x:a.x+92,y:a.y+6),end=CGPoint(x:b.x+92,y:b.y-6)
                            path.move(to:start)
                            path.addCurve(to:end,control1:CGPoint(x:start.x+bend,y:start.y),control2:CGPoint(x:end.x+bend,y:end.y))
                            var tip=Path();tip.move(to:end);tip.addLine(to:CGPoint(x:end.x+8,y:end.y-4));tip.addLine(to:CGPoint(x:end.x+8,y:end.y+4));tip.closeSubpath()
                            ctx.fill(tip,with:.color(.blue))
                        }else{
                            path.move(to:a)
                            path.addQuadCurve(to:b,control:CGPoint(x:(a.x+b.x)/2+120,y:(a.y+b.y)/2-75))
                        }
                        ctx.stroke(path,with:.color(.blue.opacity(0.65)),style:StrokeStyle(lineWidth:1.6,dash:[6,4]))
                    }
                }
            }
            Button{create(nil)}label:{Label(lib.mapID==nil ? "我的笔记" : "添加分支",systemImage:"plus").font(.headline).foregroundStyle(.white).frame(width:150,height:56).background(accent,in:Capsule())}.buttonStyle(.plain)
                .dropDestination(for:String.self){v,_ in return move(v,nil)}.position(m.root)
            ForEach(graph.live){n in if let p=m.points[n.id]{node(n).position(p)}}
        }.frame(width:m.size.width,height:m.size.height)
    }
    var body:some View{
        let m=MapLayout(graph,folded)
        VStack(spacing:12){
            HStack{
                Button{open=false}label:{Label("笔记库",systemImage:"chevron.left")}
                Menu(lib.db.maps.first{$0.id==lib.mapID}?.name ?? "全部笔记"){
                    Button("全部笔记"){lib.mapID=nil;folded=[]}
                    ForEach(lib.db.maps){map in Button(map.name){lib.mapID=map.id;folded=[]}}
                }.frame(maxWidth:170)
                Button("新建导图"){title="";makingMap=true}
                if lib.mapID != nil {
                    Menu("加入已有笔记"){
                        ForEach(lib.db.live.filter{n in !graph.notes.contains{$0.id==n.id}}){n in
                            Button(n.name){_=move([n.id.uuidString],nil)}
                        }
                    }.fixedSize()
                }
                Spacer()
                Toggle("显示双链",isOn:$refs)
                Slider(value:$scale,in:0.4...1.4).frame(width:90)
                Button("＋ 主题"){create(nil)}
                Button("导入 XMind"){lib.load("")}
                Button("导出 XMind"){lib.exportIndex(true)}
            }.padding(.horizontal,20).padding(.top,14)
            Text("点击标题打开笔记，拖到另一张卡片上调整上级。橙色实线表示层级，蓝色虚线表示笔记链接。").font(.callout).foregroundStyle(.secondary)
            ScrollView([.horizontal,.vertical]){
                drawing(m).scaleEffect(scale,anchor:.topLeading).frame(width:m.size.width*scale,height:m.size.height*scale,alignment:.topLeading).padding(24)
            }.background(Color(white:0.963))
        }.background(.white).alert("新建导图",isPresented:$makingMap){
            TextField("中心笔记标题",text:$title)
            Button("取消",role:.cancel){}
            Button("创建"){var n=Note(title:title);n.isMap=true;lib.db.notes.append(n);lib.mapID=n.id;lib.changed()}
        }.alert("新建主题笔记",isPresented:$creating){
            TextField("主题名称",text:$title);Button("取消",role:.cancel){}
            Button("添加"){let n=Note(title:title);lib.db.notes.append(n);_=lib.db.join(n.id,lib.mapID,target);if let target{folded.remove(target)};lib.changed()}
        }
    }
}
