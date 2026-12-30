import SwiftUI
import PDFKit
struct Block:Codable,Identifiable,Equatable {
    var id=UUID()
    var origin:CGPoint
    var text=""
    var size=20.0
    var bold=false
    var underline=false
    var color=0
    var width=380.0
    var image:Data?
    var ratio=1.0
    var markup:Bool?
    var font:NSFont {NSFont.systemFont(ofSize:size,weight:bold ? .bold : .regular)}
    var attributes:[NSAttributedString.Key:Any] {
        let style=NSMutableParagraphStyle()
        style.minimumLineHeight=max(32,size*1.35)
        return [.font:font,.foregroundColor:colors.indices.contains(color) ? colors[color] : NSColor.black,.paragraphStyle:style,.underlineStyle:underline ? 1 : 0]
    }
    var h:CGFloat {
        if image != nil {return width*ratio}
        let bounds=((text+"\u{200b}") as NSString).boundingRect(with:NSSize(width:width,height:100000),options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:attributes)
        return ceil(max(32,bounds.height))+5
    }
    func draw(){
        let rect=CGRect(origin:origin,size:CGSize(width:width,height:h))
        if let image {
            NSImage(data:image)?.draw(in:rect,from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
        } else {
            (text as NSString).draw(with:rect,options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:attributes)
        }
    }
}
extension Sheet {
    var items:[Block] {
        get {
            if let blocks{return blocks}
            return text.isEmpty ? [] : [Block(id:id,origin:origin,text:text,width:max(50,772-origin.x))]
        }
        set {blocks=newValue;text=newValue.map(\.text).joined(separator:"\n")}
    }
}
struct Writing:NSViewRepresentable {
    let block:Block
    var update:(String)->Void
    final class Handler:NSObject,NSTextViewDelegate {
        var update:(String)->Void={_ in}
        func textDidChange(_ notification:Notification){
            if let view=notification.object as? NSTextView {update(view.string)}
        }
    }
    func makeCoordinator()->Handler{Handler()}
    func makeNSView(context:Context)->NSTextView{
        let v=NSTextView(frame:CGRect(x:0,y:0,width:block.width,height:block.h))
        v.textContainerInset = .zero
        v.textContainer?.lineFragmentPadding=0
        v.isRichText=false;v.drawsBackground=false;v.allowsUndo=true
        v.isHorizontallyResizable=false;v.isVerticallyResizable=false
        v.textContainer?.widthTracksTextView=true
        v.textContainer?.heightTracksTextView=false
        v.textContainer?.containerSize=CGSize(width:block.width,height:100000)
        v.string=block.text
        v.delegate=context.coordinator
        DispatchQueue.main.async {v.window?.makeFirstResponder(v);v.setSelectedRange(NSRange(location:v.string.utf16.count,length:0))}
        return v
    }
    func updateNSView(_ v:NSTextView,context:Context){
        context.coordinator.update=update
        if v.hasMarkedText(){return}
        if v.string != block.text {v.string=block.text}
        if !NSDictionary(dictionary:v.typingAttributes).isEqual(to:block.attributes){
            v.textStorage?.setAttributes(block.attributes,range:NSRange(location:0,length:v.string.utf16.count))
            v.typingAttributes=block.attributes
        }
    }
}
struct FloatingBlock:View {
    var block:Block
    var scale:CGFloat
    var limit:CGFloat
    var change:(Block)->Void
    var delete:()->Void
    @LocalState var start:Block?
    var body:some View{
        ZStack(alignment:.topLeading){
            if let image=block.image,let src=NSImage(data:image){
                Image(nsImage:src).resizable()
            }else{
                Writing(block:block){text in var b=block;b.text=text;change(b)}
            }
        }.frame(width:block.width,height:block.h)
        .scaleEffect(scale,anchor:.topLeading)
        .frame(width:block.width*scale,height:block.h*scale,alignment:.topLeading)
        .overlay(Rectangle().stroke(accent,lineWidth:1).allowsHitTesting(false))
        .overlay(alignment:.topLeading){
            HStack(spacing:12){
                Image(systemName:"arrow.up.and.down.and.arrow.left.and.right").frame(width:32,height:23).contentShape(Rectangle()).gesture(drag(false))
                Button(action:delete){Image(systemName:"trash")}.buttonStyle(.plain).padding(.trailing,7)
            }.foregroundStyle(.white).background(accent,in:Capsule()).offset(y:-25)
        }
        .overlay(alignment:.bottomTrailing){
            Circle().fill(accent).frame(width:14,height:14).gesture(drag(true)).offset(x:5,y:5)
        }
        .offset(x:block.origin.x*scale,y:block.origin.y*scale)
    }
    func drag(_ resize:Bool)->some Gesture {
        DragGesture(coordinateSpace:.global).onChanged{e in
            if start==nil {start=block}
            var b=start ?? block
            let dx=e.translation.width/scale,dy=e.translation.height/scale
            if resize {b.width=min(798-b.origin.x,max(65,b.width+dx))}
            else {
                b.origin.x=max(0,min(800-b.width,b.origin.x+dx))
                b.origin.y=max(30,min(limit-32,b.origin.y+dy))
            }
            change(b)
        }.onEnded{_ in start=nil}
    }
}
typealias LocalState<V> = SwiftUI.State<V>

final class PressureMeter:ObservableObject {
    static let shared=PressureMeter()
    @Published var summary="待试写"
    private var minimum=1.0,maximum=0.0,last=0.0
    private var count=0
    func begin(){minimum=1;maximum=0;count=0;last=0}
    func add(_ value:Double){
        count+=1
        minimum=min(minimum,value);maximum=max(maximum,value)
        let now=ProcessInfo.processInfo.systemUptime
        if now-last>0.09 {last=now;show()}
    }
    func show(){
        let lo=Int((minimum*100).rounded()),hi=Int((maximum*100).rounded())
        let result=count==0 || maximum==0 ? "未收到压力" : (hi==lo ? "固定 \(hi)%" : "\(lo)–\(hi)%")
        if summary != result{summary=result}
    }
}
struct PressureControl:View{
    @AppStorage("inkPressure") var enabled=true
    @ObservedObject var meter=PressureMeter.shared
    var body:some View{
        HStack(spacing:6){
            Toggle("压感",isOn:$enabled).toggleStyle(.switch).controlSize(.small)
            if enabled {Text(meter.summary).monospacedDigit().foregroundStyle(.secondary).frame(width:88,alignment:.leading)}
        }.help("钢笔从轻到重画一笔，查看实测压力范围。固定读数说明未检测到压力变化。")
    }
}

extension Stroke {
    mutating func sample(_ point:CGPoint,pressure:Double?){
        if let pressure,pressure.isFinite {
            if pressures==nil {pressures=Array(repeating:0.5,count:points.count)}
            pressures?.append(max(0,min(pressure,1)))
        }else if pressures != nil{
            let prior=pressures?.last ?? 0.5
            pressures?.append(prior)
        }
        points.append(point)
    }
    func variableInk(_ c:CGContext,clip:CGRect?=nil)->Bool{
        guard !marker,let samples=pressures,samples.count==points.count,
              let first=points.first,let high=samples.max(),high>0, samples.contains(where:{abs($0-0.5)>0.002}) else{return false}
        c.saveGState();defer{c.restoreGState()}
        c.setFillColor(colors[color].cgColor)
        let visible=clip?.insetBy(dx:-size-1,dy:-size-1)
        var filtered=samples[0]
        func radius(_ p:Double)->CGFloat{size*(0.15+0.85*pow(max(0,min(p,1)),0.72))}
        var a=first,r=radius(filtered)
        c.fillEllipse(in:CGRect(x:a.x-r,y:a.y-r,width:2*r,height:2*r))
        for i in 1..<points.count {
            let b=points[i]
            let previous=filtered
            filtered=filtered*0.35+samples[i]*0.65
            if let v=visible,(max(a.x,b.x)<v.minX || min(a.x,b.x)>v.maxX || max(a.y,b.y)<v.minY || min(a.y,b.y)>v.maxY) {
                a=b;r = -1;continue
            }
            if r<0 {r=radius(previous)}
            let t=radius(filtered),dx=b.x-a.x,dy=b.y-a.y
            let length=hypot(dx,dy)
            if length>0.0001 {
                let x = -dy/length,y=dx/length
                c.move(to:CGPoint(x:a.x+r*x,y:a.y+r*y))
                c.addLine(to:CGPoint(x:b.x+t*x,y:b.y+t*y))
                c.addLine(to:CGPoint(x:b.x-t*x,y:b.y-t*y))
                c.addLine(to:CGPoint(x:a.x-r*x,y:a.y-r*y))
                c.closePath();c.fillPath()
            }
            c.fillEllipse(in:CGRect(x:b.x-t,y:b.y-t,width:2*t,height:2*t))
            a=b;r=t
        }
        return true
    }
}
