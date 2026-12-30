import SwiftUI
import PDFKit

func height(_ p:PDFPage?) -> CGFloat {
    guard let b=p?.bounds(for:.cropBox), b.width>0 else{return 1131}
    return max(1,800*b.height/b.width)
}
func ink(_ stroke:Stroke,_ c:CGContext,clip:CGRect?=nil){
    if stroke.variableInk(c,clip:clip){return}
    guard let a=stroke.points.first else{return}
    c.saveGState()
    c.setStrokeColor(colors[stroke.color].withAlphaComponent(stroke.opacity ?? (stroke.marker ? 0.32 : 1)).cgColor)
    c.setLineWidth(stroke.size)
    c.setLineCap(.round); c.setLineJoin(.round)
    c.move(to:a); c.addLine(to:CGPoint(x:a.x+0.01,y:a.y))
    for p in stroke.points.dropFirst(){c.addLine(to:p)}
    c.strokePath()
    c.restoreGState()
}
func paint(_ s:Sheet,_ p:PDFPage?,_ c:CGContext,showText:Bool=true,showInk:Bool=true){
    let h=height(p)
    c.setFillColor(NSColor.white.cgColor); c.fill(CGRect(x:0,y:0,width:800,height:h))
    if let page=p {
        c.saveGState()
        c.translateBy(x:0,y:h)
        let scale=800/page.bounds(for:.cropBox).width
        c.scaleBy(x:scale,y:-scale)
        page.draw(with:.cropBox,to:c)
        c.restoreGState()
    } else if s.pattern=="方格" || s.pattern=="点阵" {
        c.setFillColor(NSColor(white:0.82,alpha:1).cgColor)
        for x in stride(from:CGFloat(16),through:784,by:24){
            if s.pattern=="方格" {c.fill(CGRect(x:x,y:16,width:0.6,height:1104))}
            for y in stride(from:CGFloat(16),through:1120,by:24){
                if s.pattern=="点阵" {c.fillEllipse(in:CGRect(x:x,y:y,width:2,height:2))}
                else if x==16 {c.fill(CGRect(x:16,y:y,width:768,height:0.6))}
            }
        }
    } else if s.ruled {
        c.setStrokeColor(NSColor(white:0.88,alpha:1).cgColor)
        for y in stride(from:82,through:1100,by:32){c.move(to:CGPoint(x:36,y:y));c.addLine(to:CGPoint(x:764,y:y))}
        c.strokePath()
    }
    if showText {for item in s.items {item.draw()}}
    if showInk {for line in s.strokes {ink(line,c)}}
}
func renderPDF(_ n:Note)throws -> Data {
    let data=NSMutableData()
    guard let consumer=CGDataConsumer(data:data),let c=CGContext(consumer:consumer,mediaBox:nil,nil) else{throw Problem("无法创建 PDF。")}
    let doc=n.pdf.flatMap{PDFDocument(data:$0)}
    for s in n.pages {
        let p=s.background(doc)
        var rect=CGRect(x:0,y:0,width:800,height:height(p))
        c.beginPage(mediaBox:&rect)
        c.saveGState()
        c.translateBy(x:0,y:rect.height); c.scaleBy(x:1,y:-1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=NSGraphicsContext(cgContext:c,flipped:true)
        paint(s,p,c)
        NSGraphicsContext.restoreGraphicsState()
        c.restoreGState(); c.endPage()
    }
    c.closePDF()
    return data as Data
}
enum Mode:String,CaseIterable {
    case read="阅读", type="文字", pen="钢笔", mark="荧光笔", erase="整笔擦除", select="框选", line="直线", box="矩形", oval="椭圆"
    var icon:String {
        switch self {case .read:return "hand.raised";case .type:return "textformat";case .pen:return "pencil.tip";case .mark:return "highlighter";case .erase:return "eraser";case .select:return "selection.pin.in.out";case .line:return "line.diagonal";case .box:return "rectangle";case .oval:return "circle"}
    }
}
final class PaperView:NSView {
    override var isFlipped:Bool {true}
    let history=InkPlane()
    let feedback=InkPlane()
    private(set) var cursorSuppressed=false
    private var draftArea=CGRect.null
    override init(frame:NSRect){
        super.init(frame:frame)
        wantsLayer=true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        history.attach(to:self,transient:false)
        feedback.attach(to:self,transient:true)
        NotificationCenter.default.addObserver(self,selector:#selector(resetPointer),name:NSApplication.didResignActiveNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(resigned(_:)),name:NSWindow.didResignKeyNotification,object:nil)
    }
    required init?(coder:NSCoder){fatalError("PaperView requires a frame")}
    @objc private func resigned(_ note:Notification){
        if note.object as? NSWindow === window {resetPointer()}
    }
    private func suppressCursor(){
        guard !cursorSuppressed,window != nil else{return}
        NSCursor.hide();cursorSuppressed=true
    }
    @objc func restoreCursor(){
        guard cursorSuppressed else{return}
        NSCursor.unhide();cursorSuppressed=false
    }
    override func viewWillMove(toWindow next:NSWindow?){
        resetPointer();super.viewWillMove(toWindow:next)
    }
    override func viewDidHide(){resetPointer();super.viewDidHide()}
    override func setFrameSize(_ size:NSSize){
        let changed=size != frame.size
        super.setFrameSize(size)
        if changed {refreshNib();needsDisplay=true;history.needsDisplay=true;feedback.needsDisplay=true}
    }
    func clearFeedback(){
        feedback.invalidate(draftArea);draftArea = .null
    }
    var sheet=Sheet()
    var page:PDFPage?
    var mode=Mode.read {didSet{if oldValue != mode {restoreCursor();refreshNib()}}}
    var brush=Stroke(color:0,size:3,marker:false,points:[]) {
        didSet {
            if oldValue.size != brush.size || oldValue.color != brush.color || oldValue.opacity != brush.opacity {refreshNib()}
        }
    }
    var showHoverNib=true {didSet{if oldValue != showHoverNib {refreshNib()}}}
    // Keep hiding scoped to the canvas even when the pointer leaves without a click.
    private static let invisibleNib=NSCursor(image:NSImage(size:NSSize(width:4,height:4),flipped:false){ _ in true },hotSpot:NSPoint(x:2,y:2))
    private var cachedNib:NSCursor?
    private var nibTracking:NSTrackingArea?
    private var appliedNib:NSCursor?
    private var pendingHover=false
    private func releaseNib(){
        if let appliedNib,NSCursor.current === appliedNib {NSCursor.arrow.set()}
        appliedNib=nil
    }
    private func refreshNib(){
        cachedNib=nil
        if hoverNib()==nil {releaseNib()}
        if window != nil {updateTrackingAreas();scheduleHover()}
    }
    override func updateTrackingAreas(){
        super.updateTrackingAreas()
        let needed=hoverNib() != nil
        if needed && nibTracking==nil {
            let area=NSTrackingArea(rect:.zero,options:[.activeInKeyWindow,.inVisibleRect,.mouseEnteredAndExited,.mouseMoved,.cursorUpdate],owner:self,userInfo:nil)
            addTrackingArea(area);nibTracking=area
        } else if !needed,let area=nibTracking {
            removeTrackingArea(area);nibTracking=nil
        }
    }
    private func applyHover(at location:NSPoint){
        guard let window,window.isKeyWindow,!isHiddenOrHasHiddenAncestor,
              visibleRect.contains(convert(location,from:nil)),let nib=hoverNib(),
              let root=window.contentView,root.hitTest(root.superview?.convert(location,from:nil) ?? location) === self else {
            releaseNib();return
        }
        if NSCursor.current !== nib {nib.set()}
        appliedNib=nib
    }
    // SwiftUI can reset the cursor later in the same event. Check again after
    // dispatch, using the current pointer and hit view, never stale coordinates.
    private func scheduleHover(){
        guard !pendingHover,nibTracking != nil else{return}
        pendingHover=true
        DispatchQueue.main.async { [weak self] in
            guard let self else{return}
            self.pendingHover=false
            guard let w=self.window,w.isKeyWindow,self.nibTracking != nil else{return}
            self.applyHover(at:w.mouseLocationOutsideOfEventStream)
        }
    }
    private func handleHover(_ event:NSEvent){
        applyHover(at:event.locationInWindow)
        scheduleHover()
    }
    override func cursorUpdate(with event:NSEvent){handleHover(event)}
    override func mouseEntered(with event:NSEvent){handleHover(event)}
    override func mouseMoved(with event:NSEvent){handleHover(event)}
    override func mouseExited(with event:NSEvent){releaseNib()}
    @objc private func resetPointer(){restoreCursor();releaseNib()}
    func hoverNib()->NSCursor? {
        guard [.pen,.mark,.line,.box,.oval,.erase].contains(mode),bounds.width>0 else{return nil}
        if !showHoverNib && mode != .erase {return Self.invisibleNib}
        if let cachedNib{return cachedNib}
        let erasing=mode == .erase
        let diameter=min(60,max(erasing ? 8 : 3,(erasing ? 22 : brush.size)*bounds.width/800))
        let radius=ceil(diameter/2)+2
        let color=erasing ? NSColor.systemOrange : colors[brush.color]
        let hollow=erasing || mode == .mark || diameter>7
        let alpha=mode == .mark ? brush.opacity ?? 0.32 : 0.12
        let image=NSImage(size:NSSize(width:2*radius,height:2*radius),flipped:false){ _ in
            let path=NSBezierPath(ovalIn:NSRect(x:radius-diameter/2,y:radius-diameter/2,width:diameter,height:diameter))
            NSColor.white.withAlphaComponent(0.9).setStroke()
            path.lineWidth=2.5;path.stroke()
            color.withAlphaComponent(hollow ? alpha : 1).setFill();path.fill()
            if hollow {
                color.setStroke();path.lineWidth=1;path.stroke()
            }
            return true
        }
        let nib=NSCursor(image:image,hotSpot:NSPoint(x:radius,y:radius))
        cachedNib=nib
        return nib
    }
    var draft:Stroke?
    var commit:([Stroke])->Void={_ in}
    var moveText:(CGPoint)->Void={_ in}
    var removed=false
    var temporary=false
    var longHold=false
    var rightHeld=false
    var pending:DispatchWorkItem?
    var lastPoint:CGPoint?
    var lastErase:CGPoint?
    var trackPressure=false
    var tabletSample:(TimeInterval,Double)?
    override func tabletPoint(with event:NSEvent){
        if !contact && !rightHeld {handleHover(event)}
        tabletSample=(event.timestamp,Double(event.pressure))
    }
    func pressureValue(_ e:NSEvent)->Double?{
        if let sample=tabletSample,abs(e.timestamp-sample.0)<0.018 {return sample.1}
        let tablet=e.cgEvent?.getDoubleValueField(.tabletEventPointPressure) ?? 0
        if tablet>0 && tablet<=1{return tablet}
        let force=Double(e.pressure)
        if force>0 && force<=1 {
            if e.subtype != .tabletPoint && (force==1 || force==0.5) && draft?.pressures==nil{return nil}
            return force
        }
        if e.subtype == .tabletPoint{return 0}
        return nil
    }
    var contact=false
    var modifierHeld=false
    func buttonChanged(_ pressed:Bool){
        guard contact,mode != .read,let p=lastPoint else{return}
        if pressed {erase(at:p)}
        else if temporary && !longHold && !rightHeld && !modifierHeld {finishErase()}
    }
    func finishErase(){
        temporary=false;lastErase=nil;selection=nil;picked=[]
        if removed {removed=false;commit(sheet.strokes)}
        feedback.needsDisplay=true
    }
    func erase(at p:CGPoint){
        pending?.cancel();pending=nil
        if let d=draft,d.points.count>1 && !longHold && !temporary {
            sheet.strokes.append(d);commit(sheet.strokes)
        }
        if draft != nil {history.replace(sheet.strokes);clearFeedback()}
        draft=nil;temporary=true
        let a=lastErase ?? p
        lastErase=p
        let count=sheet.strokes.count
        sheet.strokes.removeAll { line in
            var start=line.points.first ?? p
            let radius=10+line.size*(line.pressures==nil ? 0.5 : 1)
            for end in line.points {
                if Self.hit(start,end,a,p,radius){return true}
                start=end
            }
            return false
        }
        if count != sheet.strokes.count {
            removed=true;history.replace(sheet.strokes);PencilButton.shared.noteErase()
        }
        feedback.invalidate(CGRect(x:a.x-13,y:a.y-13,width:26,height:26))
        feedback.invalidate(CGRect(x:p.x-13,y:p.y-13,width:26,height:26))
    }
    static func hit(_ a:CGPoint,_ b:CGPoint,_ c:CGPoint,_ d:CGPoint,_ r:CGFloat)->Bool{
        if max(a.x,b.x)+r<min(c.x,d.x) || min(a.x,b.x)-r>max(c.x,d.x) || max(a.y,b.y)+r<min(c.y,d.y) || min(a.y,b.y)-r>max(c.y,d.y){return false}
        func near(_ p:CGPoint,_ u:CGPoint,_ v:CGPoint)->Bool{
            let x=v.x-u.x,y=v.y-u.y
            let t=max(0,min(1,((p.x-u.x)*x+(p.y-u.y)*y)/max(0.00001,x*x+y*y)))
            return hypot(p.x-u.x-t*x,p.y-u.y-t*y)<=r
        }
        func cross(_ u:CGPoint,_ v:CGPoint,_ p:CGPoint)->CGFloat{(v.x-u.x)*(p.y-u.y)-(v.y-u.y)*(p.x-u.x)}
        if cross(a,b,c)*cross(a,b,d)<0 && cross(c,d,a)*cross(c,d,b)<0{return true}
        return near(a,c,d) || near(b,c,d) || near(c,a,b) || near(d,a,b)
    }
    override func rightMouseDown(with e:NSEvent){
        guard mode != .read else{return}
        rightHeld=true;suppressCursor();erase(at:point(e))
    }
    override func rightMouseDragged(with e:NSEvent){if rightHeld{erase(at:point(e))}}
    override func rightMouseUp(with e:NSEvent){rightHeld=false;if !contact {restoreCursor();scheduleHover()};if temporary{finishErase()}}
    override func otherMouseDown(with e:NSEvent){rightMouseDown(with:e)}
    override func otherMouseDragged(with e:NSEvent){rightMouseDragged(with:e)}
    override func otherMouseUp(with e:NSEvent){rightMouseUp(with:e)}
    func penErase(_ e:NSEvent)->Bool{
        let key=UserDefaults.standard.string(forKey:"eraserModifier")
        let flag:NSEvent.ModifierFlags=key=="Shift" ? .shift : key=="Control" ? .control : .option
        modifierHeld=e.modifierFlags.contains(flag) || (e.subtype == .tabletPoint && (e.buttonMask.rawValue & 6) != 0)
        return modifierHeld || PencilButton.shared.down || rightHeld || longHold
    }
    var anchor=CGPoint.zero
    var selection:CGRect?
    var picked=Set<Int>()
    var moving=false
    var original=[Stroke]()
    override var acceptsFirstResponder:Bool {true}
    override func keyDown(with event:NSEvent){
        if mode == .select && [51,117].contains(event.keyCode) && !picked.isEmpty {
            sheet.strokes=sheet.strokes.enumerated().compactMap{picked.contains($0.offset) ? nil : $0.element}
            selection=nil;picked=[];history.replace(sheet.strokes);commit(sheet.strokes);feedback.needsDisplay=true
        }else{super.keyDown(with:event)}
    }
    override func draw(_ dirtyRect:NSRect){
        guard let c=NSGraphicsContext.current?.cgContext else{return}
        c.saveGState()
        c.scaleBy(x:bounds.width/800,y:bounds.width/800)
        paint(sheet,page,c,showInk:false)
        c.restoreGState()
    }
    func drawFeedback(_ c:CGContext,_ clip:CGRect){
        if let draft {ink(draft,c,clip:clip)}
        if let p=lastErase,temporary {
            let r=CGRect(x:p.x-11,y:p.y-11,width:22,height:22)
            c.setFillColor(NSColor.systemOrange.withAlphaComponent(0.22).cgColor);c.fillEllipse(in:r)
            c.setStrokeColor(NSColor.systemOrange.cgColor);c.setLineWidth(2);c.strokeEllipse(in:r)
        }
        if let r=selection,mode == .select {
            c.setFillColor(NSColor.systemBlue.withAlphaComponent(0.09).cgColor);c.fill(r)
            c.setLineDash(phase:0,lengths:[6,4]);c.setLineWidth(1.6);c.setStrokeColor(NSColor.systemBlue.cgColor);c.stroke(r)
        }
    }
    func point(_ e:NSEvent)->CGPoint{
        let p=convert(e.locationInWindow,from:nil)
        return CGPoint(x:p.x*800/bounds.width,y:p.y*800/bounds.width)
    }
    override func mouseDown(with e:NSEvent){
        if [.pen,.mark,.erase,.line,.box,.oval].contains(mode){suppressCursor()}
        trackPressure=mode == .pen && UserDefaults.standard.object(forKey:"inkPressure") as? Bool != false
        if trackPressure{PressureMeter.shared.begin()}
        pending?.cancel();longHold=false
        anchor=point(e);lastPoint=anchor;contact=true
        PencilButton.shared.touching=self
        if mode != .read {PencilButton.shared.contactBegan()}
        if mode != .read && penErase(e){erase(at:anchor);return}
        if (mode == .pen || mode == .mark) && UserDefaults.standard.object(forKey:"disableHoldErase") as? Bool == false{
            let job=DispatchWorkItem{[weak self] in
                guard let self,self.contact,self.draft != nil,self.pending != nil else{return}
                self.longHold=true;self.erase(at:self.anchor)
            }
            pending=job;DispatchQueue.main.asyncAfter(deadline:.now()+0.48,execute:job)
        }
        window?.makeFirstResponder(self)
        if mode == .type {moveText(anchor);return}
        if mode == .select {
            moving=selection?.contains(anchor)==true && !picked.isEmpty
            original=sheet.strokes
            if !moving {picked=[];selection=nil}
            feedback.needsDisplay=true;return
        }
        if mode != .read && mode != .erase {draft=brush}
        mouseDragged(with:e)
    }
    override func mouseDragged(with e:NSEvent){
        let p=point(e)
        lastPoint=p
        if hypot(p.x-anchor.x,p.y-anchor.y)*bounds.width/800>5 {pending?.cancel();pending=nil}
        if mode != .read && (penErase(e) || mode == .erase){erase(at:p);return}
        if temporary {finishErase()}
        if contact && draft==nil && (mode == .pen || mode == .mark){draft=brush;anchor=p}
        if mode == .select && !temporary {
            if moving {
                let dx=p.x-anchor.x,dy=p.y-anchor.y
                for i in picked where original.indices.contains(i) && sheet.strokes.indices.contains(i) {
                    sheet.strokes[i].points=original[i].points.map{CGPoint(x:$0.x+dx,y:$0.y+dy)}
                }
            }else{selection=CGRect(x:anchor.x,y:anchor.y,width:p.x-anchor.x,height:p.y-anchor.y).standardized}
        } else if mode == .line && !temporary {draft?.points=[anchor,p]}
        else if mode == .box && !temporary {draft?.points=[anchor,CGPoint(x:p.x,y:anchor.y),p,CGPoint(x:anchor.x,y:p.y),anchor]}
        else if mode == .oval && !temporary {
            let cx=(p.x+anchor.x)/2,cy=(p.y+anchor.y)/2
            var pts=[CGPoint]()
            for i in 0...96 {let t=CGFloat(i)*CGFloat.pi/48;pts.append(CGPoint(x:cx+(p.x-cx)*cos(t),y:cy+(p.y-cy)*sin(t)))}
            draft?.points=pts
        } else if draft != nil{
            let pressure=trackPressure ? pressureValue(e) : nil
            if let pressure {PressureMeter.shared.add(pressure)}
            if let r=draft?.appendTip(p,pressure:pressure),!r.isNull {
                draftArea=draftArea.union(r);feedback.invalidate(r)
            }
            return
        }
        if moving {history.replace(sheet.strokes)}
        feedback.needsDisplay=true
    }
    override func mouseUp(with e:NSEvent){
        restoreCursor();scheduleHover()
        if (mode == .pen || mode == .mark),draft != nil,!temporary {
            _=draft?.appendTip(point(e),pressure:nil,ending:true)
        }
        pending?.cancel();pending=nil;contact=false;longHold=false;modifierHeld=false;lastPoint=nil
        if PencilButton.shared.touching === self {PencilButton.shared.touching=nil;PencilButton.shared.clearPulse()}
        if temporary {finishErase();return}
        if mode == .select {
            if moving {selection=selection?.offsetBy(dx:point(e).x-anchor.x,dy:point(e).y-anchor.y);moving=false;commit(sheet.strokes)}
            else if let r=selection {
                picked=Set(sheet.strokes.indices.filter{i in sheet.strokes[i].points.contains{r.contains($0)}})
            }
            original=[]
        }
        if trackPressure {PressureMeter.shared.show()}
        if let d=draft,!d.points.isEmpty {
            sheet.strokes.append(d);draft=nil;history.replace(sheet.strokes);commit(sheet.strokes)
        } else if removed {removed=false;commit(sheet.strokes)}
        if mode == .pen || mode == .mark {clearFeedback()} else {feedback.needsDisplay=true}
    }
}
struct HoverNibControl:View {
    @AppStorage("showHoverNib") var shown=true
    var body:some View {
        Toggle(isOn:$shown){Label("显示悬停笔尖",systemImage:shown ? "eye" : "eye.slash")}
            .toggleStyle(.button).labelStyle(.iconOnly).fixedSize()
            .help(shown ? "隐藏悬停笔尖" : "显示悬停笔尖")
    }
}
struct Paper:NSViewRepresentable {
    @AppStorage("showHoverNib") var showHoverNib=true
    let sheet:Sheet
    let page:PDFPage?
    var mode=Mode.read
    var brush=Stroke(color:0,size:3,marker:false,points:[])
    var commit:([Stroke])->Void={_ in}
    var moveText:(CGPoint)->Void={_ in}
    func makeNSView(context:Context)->PaperView {PaperView()}
    func updateNSView(_ v:PaperView,context:Context){
        let old=v.sheet
        let newPage=old.id != sheet.id
        let backgroundChanged=newPage || v.page !== page || old.text != sheet.text ||
            old.blocks != sheet.blocks || old.origin != sheet.origin || old.ruled != sheet.ruled || old.pattern != sheet.pattern
        if mode != v.mode || newPage || (v.selection != nil && old.strokes != sheet.strokes) {
            v.selection=nil;v.picked=[];v.feedback.needsDisplay=true
        }
        if newPage {
            v.pending?.cancel();v.restoreCursor();v.contact=false;v.temporary=false
            v.lastErase=nil;v.draft=nil;v.removed=false;v.clearFeedback()
        }
        if !v.removed && !v.moving {
            v.sheet=sheet
            v.history.replace(sheet.strokes)
        }
        v.showHoverNib=showHoverNib
        v.page=page;v.mode=mode;v.brush=brush
        v.commit=commit;v.moveText=moveText
        if backgroundChanged {v.needsDisplay=true}
    }
}
import IOKit.hid

final class PencilButton:ObservableObject {
    static let shared=PencilButton()
    @Published var down=false
    @Published var driver="系统按键"
    @Published var permission=false
    private var monitor:Any?
    private var manager:IOHIDManager?
    private var keyboard=false
    private var hardware=false
    private let exclusive=false
    private var history=[String]()
    private var count=0
    private let logQueue=DispatchQueue(label:"InkNotes.pen-log",qos:.utility)
    private func record(_ line:String){
        let time=String(format:"%.3f",ProcessInfo.processInfo.systemUptime)
        history.append(time+" "+line)
        if history.count>80{history.removeFirst()}
        let log=history.joined(separator:"\n")
        logQueue.async{try? log.write(to:Library.localRoot.appendingPathComponent("PencilStatus.txt"),atomically:true,encoding:.utf8)}
    }
    func noteErase(){record("ink erased")}
    func noteSave(){record("save command")}

    private var lastPress = -Double.infinity
    private var lastRelease = -Double.infinity
    private var used=false
    private var armed=false
    private var expiry:DispatchWorkItem?
    @Published var signal=""
    func report(_ bytes:[UInt8],id:UInt32){
        guard id==2 || (id==0 && bytes.count==3 && bytes.first==2) else{return}
        guard bytes.count==2 || (bytes.count==3 && bytes.first==2) else{return}
        let held=bytes.suffix(2).contains{$0 != 0}
        guard held != hardware else{return}
        hardware=held;record(held ? "Pencil down" : "Pencil up")
        keyboard=false
        let now=ProcessInfo.processInfo.systemUptime
        if held {
            lastPress=now;used=touching?.contact==true
            expiry?.cancel();armed=false;signal="侧键按下"
        }else{
            lastRelease=now;signal="侧键已松开 · "+String(count)+" 条报告"
            if !used && now-lastPress<0.18 {
                armed=true
                let item=DispatchWorkItem{[weak self] in self?.clearPulse()}
                expiry=item;DispatchQueue.main.asyncAfter(deadline:.now()+0.8,execute:item)
            }
        }
        refresh()
    }
    func contactBegan(){
        if hardware || armed {used=true;expiry?.cancel()}
    }
    func clearPulse(){
        expiry?.cancel();expiry=nil
        if armed {armed=false;refresh()}
    }
    var captureSave:Bool{
        let now=ProcessInfo.processInfo.systemUptime
        return !exclusive && (hardware || keyboard || now-lastRelease<0.12)
    }
    private var tail=false
    weak var touching:PaperView?
    func setKey(_ held:Bool){
        record(held ? "F21 down" : "F21 up");keyboard=held
        refresh()
    }
    private func refresh(){
        let value=keyboard || hardware || tail || armed
        guard value != down else{return}
        down=value
        record(value ? "eraser on" : "eraser off");touching?.buttonChanged(value)
    }
    func start(){
        guard monitor==nil else{return}
        monitor=NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.keyUp,.tabletProximity]){ [weak self] e in
            guard let self else{return e}
            if e.type == .tabletProximity{
                self.tail=e.isEnteringProximity && e.pointingDeviceType == .eraser
                self.refresh()
            }else if self.captureSave && e.modifierFlags.contains(.command) && e.keyCode==1 {
                return nil
            }else if e.charactersIgnoringModifiers?.unicodeScalars.first?.value==0xF718 {
                self.setKey(e.type == .keyDown)
                return nil
            }
            return e
        }
        if UserDefaults.standard.object(forKey:"onePlusDirect") as? Bool != false{connect()}
    }
    func stop(){
        record("editor inactive")
        if let monitor{NSEvent.removeMonitor(monitor)}
        monitor=nil
        if let m=manager {
            IOHIDManagerUnscheduleFromRunLoop(m,CFRunLoopGetMain(),CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(m,exclusive ? IOOptionBits(kIOHIDOptionsTypeSeizeDevice) : 0)
            manager=nil
        }
        expiry?.cancel();armed=false;lastRelease = -.infinity
        keyboard=false;hardware=false;tail=false;refresh();touching=nil
    }
    func retry(){
        stop();signal="";start()
    }
    private func connect(){
        let m=IOHIDManagerCreate(kCFAllocatorDefault,0)
        // Only the dedicated Bluetooth button interface, never the tablet digitizer or a regular keyboard.
        IOHIDManagerSetDeviceMatching(m,["Product":"OnePlus Pencil","VendorID":13066,"ProductID":1,"PrimaryUsagePage":1,"PrimaryUsage":6] as CFDictionary)
        IOHIDManagerRegisterInputReportCallback(m,{_,result,_,type,id,buffer,count in
            guard result==0,type==kIOHIDReportTypeInput,count>0 && count<=3 else{return}
            let button=PencilButton.shared
            guard button.manager != nil else{return}
            let report=Array(UnsafeBufferPointer(start:buffer,count:count))
            button.count+=1
            button.record("pen report #"+String(button.count)+" id="+String(id))
            button.report(report,id:id)
        },nil)
        IOHIDManagerRegisterDeviceRemovalCallback(m,{_,_,_,_ in
            let s=PencilButton.shared;s.hardware=false;s.clearPulse();s.refresh()
        },nil)
        IOHIDManagerScheduleWithRunLoop(m,CFRunLoopGetMain(),CFRunLoopMode.commonModes.rawValue)
        manager=m
        let status=IOHIDManagerOpen(m,0)
        record("open "+String(UInt32(bitPattern:status),radix:16)+" matched "+String(IOHIDManagerCopyDevices(m).map{CFSetGetCount($0)} ?? 0))
        let code=UInt32(bitPattern:status)
        permission=code==0xe00002e2 || code==0xe00002c1
        if permission {driver="侧键需要输入监控权限"}
        else if status != 0 {driver=String(format:"侧键连接失败 0x%08X",code)}
        else if let devices=IOHIDManagerCopyDevices(m),CFSetGetCount(devices)>0 {driver="已连接 · 等待侧键信号"}
        else {driver="等待 OnePlus Pencil"}
    }
}
struct PenStatus:View{
    @ObservedObject var button=PencilButton.shared
    var mode:Mode
    var body:some View{
        HStack{
            if button.down && mode != .read {
                Label("临时橡皮 · 松开恢复",systemImage:"eraser.fill").foregroundStyle(accent)
            }else{
                Text(mode.rawValue).foregroundStyle(.secondary)
                if UserDefaults.standard.object(forKey:"onePlusDirect") as? Bool != false{
                    Text(button.signal.isEmpty || button.permission ? button.driver : button.signal).font(.caption).foregroundStyle(.secondary)
                    if button.permission {
                        Button("重试"){button.retry()}
                        Button("打开设置"){
                            if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"){NSWorkspace.shared.open(url)}
                        }.help("如需笔侧键直连，可为墨页开启输入监控并重新打开应用")
                    }
                }
            }
        }
    }
}
