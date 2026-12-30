import AppKit

extension Stroke {
    var inkBounds:CGRect {
        guard let first=points.first else{return .null}
        var minX=first.x,maxX=first.x,minY=first.y,maxY=first.y
        for p in points.dropFirst(){
            minX=min(minX,p.x);maxX=max(maxX,p.x)
            minY=min(minY,p.y);maxY=max(maxY,p.y)
        }
        let pad=size+2
        return CGRect(x:minX-pad,y:minY-pad,width:maxX-minX+2*pad,height:maxY-minY+2*pad)
    }

    // The last point stays under the nib. Only bend the preceding segment
    // when its next sample arrives. Stored and exported geometry are identical.
    mutating func appendTip(_ point:CGPoint,pressure:Double?,ending:Bool=false)->CGRect {
        let pad=size+2
        let last=points.last ?? point
        let distance=hypot(point.x-last.x,point.y-last.y)
        if !points.isEmpty && (distance==0 || (!ending && distance<0.25)) {return .null}
        let start=points.count>1 ? points[points.count-2] : last
        let dirty=CGRect(origin:start,size:.zero).union(CGRect(origin:last,size:.zero))
            .union(CGRect(origin:point,size:.zero)).insetBy(dx:-pad,dy:-pad)
        if points.count>1 {
            let force=pressures?.last ?? pressure ?? 0.5
            let next=pressure ?? force
            let middle=CGPoint(x:(last.x+point.x)/2,y:(last.y+point.y)/2)
            // Keep sharp reversals intact, including tiny corners in handwriting.
            let dot=(last.x-start.x)*(point.x-last.x)+(last.y-start.y)*(point.y-last.y)
            if dot>=0 {
                points.removeLast()
                if pressures != nil {pressures?.removeLast()}
                let steps=Int(min(6,max(1,ceil(hypot(point.x-start.x,point.y-start.y)/3))))
                for i in 1...steps {
                    let t=CGFloat(i)/CGFloat(steps),u=1-t
                    let x=u*u*start.x+2*u*t*last.x+t*t*middle.x
                    let y=u*u*start.y+2*u*t*last.y+t*t*middle.y
                    let value=(pressure==nil && pressures==nil) ? nil : force+(next-force)*t*0.5
                    sample(CGPoint(x:x,y:y),pressure:value)
                }
            }
        }
        sample(point,pressure:pressure)
        return dirty
    }
}

// Independent transparent backing stores let AppKit reuse the page and
// finished ink without redrawing either one while a new stroke is in flight.
final class InkPlane:NSView {
    override var isFlipped:Bool {true}
    override func hitTest(_ point:NSPoint)->NSView? {nil}
    weak var paper:PaperView?
    var transient=false
    var lines=[Stroke]()
    private var boxes=[CGRect]()
    func attach(to owner:PaperView,transient:Bool){
        self.transient=transient;paper=owner
        frame=owner.bounds
        autoresizingMask=[.width,.height]
        wantsLayer=true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        owner.addSubview(self)
    }
    func invalidate(_ r:CGRect){
        guard !r.isNull,bounds.width>0 else{return}
        let scale=bounds.width/800
        setNeedsDisplay(r.applying(CGAffineTransform(scaleX:scale,y:scale)).insetBy(dx:-2,dy:-2).integral)
    }
    func replace(_ next:[Stroke]){
        guard lines != next else{return}
        var common=0
        while common<min(lines.count,next.count),lines[common]==next[common]{common+=1}
        for b in boxes.dropFirst(common){invalidate(b)}
        boxes.removeLast(boxes.count-common)
        for line in next.dropFirst(common){
            let b=line.inkBounds;boxes.append(b);invalidate(b)
        }
        lines=next
    }
    override func draw(_ rect:NSRect){
        guard let paper,let c=NSGraphicsContext.current?.cgContext,bounds.width>0 else{return}
        let scale=bounds.width/800
        c.saveGState();defer{c.restoreGState()}
        c.clip(to:rect)
        c.scaleBy(x:scale,y:scale)
        let local=rect.applying(CGAffineTransform(scaleX:1/scale,y:1/scale))
        if transient {paper.drawFeedback(c,local)}
        else {
            for i in lines.indices where boxes[i].intersects(local){ink(lines[i],c)}
        }
    }
}
