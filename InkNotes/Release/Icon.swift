import AppKit
func rgb(_ hex:Int)->NSColor {
    NSColor(srgbRed:CGFloat(hex>>16)/255,green:CGFloat((hex>>8)&255)/255,blue:CGFloat(hex&255)/255,alpha:1)
}
func icon(_ pixels:Int)->Data{
    let b=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:b)
    let c=NSGraphicsContext.current!.cgContext
    c.scaleBy(x:CGFloat(pixels)/1024,y:CGFloat(pixels)/1024)
    let tile=NSBezierPath(roundedRect:NSRect(x:100,y:100,width:824,height:824),xRadius:188,yRadius:188)
    c.saveGState();c.setShadow(offset:CGSize(width:0,height:-10),blur:20,color:NSColor.black.withAlphaComponent(0.25).cgColor)
    rgb(0xd93c23).setFill();tile.fill();c.restoreGState()
    NSGradient(starting:rgb(0xe34129),ending:rgb(0xff8850))!.draw(in:tile,angle:70)
    let paper=NSBezierPath(roundedRect:NSRect(x:264,y:202,width:496,height:620),xRadius:55,yRadius:55)
    c.saveGState();c.setShadow(offset:CGSize(width:0,height:-14),blur:26,color:rgb(0xa72e1a).withAlphaComponent(0.48).cgColor)
    rgb(0xfffcf3).setFill();paper.fill();c.restoreGState()
    for y in [335,435,535,635] {
        rgb(0xe2472a).setFill()
        NSBezierPath(roundedRect:NSRect(x:227,y:y,width:88,height:45),xRadius:22,yRadius:22).fill()
    }
    let curve=NSBezierPath()
    curve.move(to:NSPoint(x:363,y:352))
    curve.curve(to:NSPoint(x:561,y:337),controlPoint1:NSPoint(x:443,y:481),controlPoint2:NSPoint(x:413,y:244))
    curve.lineWidth=29;curve.lineCapStyle = .round;rgb(0xe84d2c).setStroke();curve.stroke()
    c.translateBy(x:531,y:382);c.rotate(by:-CGFloat.pi/5)
    let nib=NSBezierPath()
    nib.move(to:.zero)
    nib.line(to:NSPoint(x:-114,y:197))
    nib.line(to:NSPoint(x:-70,y:345))
    nib.line(to:NSPoint(x:70,y:345))
    nib.line(to:NSPoint(x:114,y:197));nib.close()
    rgb(0x20283c).setFill();nib.fill()
    rgb(0xfffcf3).setFill()
    NSBezierPath(rect:NSRect(x:-10,y:-4,width:20,height:159)).fill()
    NSBezierPath(ovalIn:NSRect(x:-29,y:139,width:58,height:58)).fill()
    rgb(0x20283c).setFill();NSBezierPath(roundedRect:NSRect(x:-74,y:367,width:148,height:49),xRadius:15,yRadius:15).fill()
    NSGraphicsContext.restoreGraphicsState()
    return b.representation(using:.png,properties:[:])!
}
for n in [16,32,128,256,512] {
    for scale in 1...2 {
        let file="icon_\(n)x\(n)"+(scale==2 ? "@2x" : "")+".png"
        try icon(n*scale).write(to:URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent(file))
    }
}
