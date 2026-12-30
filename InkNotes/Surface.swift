import SwiftUI
import PDFKit
import WebKit

enum Surface {
    case paper, pdf(Int), web(WebLayer)
}

struct WebLayer:Codable {
    var id=UUID()
    let address:String
    let title:String
    let captured:Date
    let offset:CGFloat
    let width:CGFloat
    let anchors:[WebAnchor]
    let offline:Data
    var url:URL? {
        if let u=URL(string:address),u.scheme=="inkhtml",let host=u.host,UUID(uuidString:host) != nil {return u}
        return WebClip.source(address)
    }
    private static let cache:NSCache<NSUUID,PDFDocument> = {
        let result=NSCache<NSUUID,PDFDocument>();result.countLimit=24;return result
    }()
    func background()->PDFPage? {
        if let doc=Self.cache.object(forKey:id as NSUUID){return doc.page(at:0)}
        guard let doc=PDFDocument(data:offline) else{return nil}
        Self.cache.setObject(doc,forKey:id as NSUUID)
        return doc.page(at:0)
    }
}
extension Sheet {
    var surface:Surface {
        if let web {return .web(web)}
        if let page {return .pdf(page)}
        return .paper
    }
    var hasSource:Bool {page != nil || web != nil}
    func background(_ doc:PDFDocument?)->PDFPage? {
        switch surface {
        case .paper:return nil
        case .pdf(let i):return doc?.page(at:i)
        case .web(let source):return source.background()
        }
    }
}
extension Note {
    var hasSource:Bool {pages.contains(where:{$0.hasSource})}
    var webLinks:[URL] {
        var links=pages.compactMap{$0.web?.url}
        if let key=originKey,key.hasPrefix("web:"),let url=WebClip.source(String(key.dropFirst(4))) {links.append(url)}
        var seen=Set<URL>();return links.filter{seen.insert($0).inserted}
    }
    var webSource:URL? {webLinks.first}
    mutating func record(_ target:QuestionTarget,_ question:String,_ result:String){
        let heading="## "+target.label+" · 圈问"
        research=(research.map{$0.isEmpty ? "" : $0+"\n\n"} ?? "")+heading+"\n\n"+question+"\n\n"+result
    }
}

// Keep the immutable offline drawing coordinates. Only project a stroke when
// the same text can be located unambiguously in the newly loaded document.
struct WebAnchor:Codable {
    let key:String
    let x,y,w,h:CGFloat
    var rect:CGRect {CGRect(x:x,y:y,width:w,height:h)}
    static func project(_ sheet:Sheet,_ fresh:[WebAnchor],_ scroll:CGFloat,_ viewWidth:CGFloat)->[Stroke] {
        guard let source=sheet.web,viewWidth>0 else{return []}
        let current=Dictionary(grouping:fresh,by:{$0.key})
        var strokes=[Stroke]()
        for line in sheet.strokes {
            guard let first=line.points.first else{continue}
            let start=CGPoint(x:first.x*source.width/800,y:first.y*source.width/800+source.offset)
            let candidates=source.anchors.filter{$0.rect.insetBy(dx:-6,dy:-6).contains(start)}
            guard let old=candidates.min(by:{$0.h<$1.h}),let found=current[old.key],found.count==1,
                  source.anchors.filter({$0.key==old.key}).count==1,old.w>0,old.h>0 else{continue}
            let new=found[0]
            var copy=line
            copy.points=line.points.map{p in
                let x=new.x+(p.x*source.width/800-old.x)*new.w/old.w
                let y=new.y+(p.y*source.width/800+source.offset-old.y)*new.h/old.h-scroll
                return CGPoint(x:x*800/viewWidth,y:y*800/viewWidth)
            }
            strokes.append(copy)
        }
        return strokes
    }
}
extension WebReader {
    func layout() async throws -> (anchors:[WebAnchor],scroll:CGFloat,total:CGFloat) {
        let script="""
        const keys=new Map(), rows=[];
        for (const node of document.querySelectorAll('p,li,h1,h2,h3,h4,h5,pre,td,blockquote,figcaption,img,figure,math')) {
          if(rows.length>=2400) break;
          const r=node.getBoundingClientRect();
          const key=(node.tagName+' '+(node.currentSrc||node.textContent||'').trim().replace(/\\s+/g,' ')).slice(0,240);
          if(r.width<2||r.height<2||key.length<5)continue;
          rows.push({key,x:r.x+scrollX,y:r.y+scrollY,w:r.width,h:r.height});
          keys.set(key,(keys.get(key)||0)+1);
        }
        return JSON.stringify({anchors:rows.filter(row=>keys.get(row.key)===1),scroll:scrollY,total:Math.max(document.documentElement.scrollHeight,document.body?.scrollHeight||0)});
        """
        struct ResultLayout:Decodable {var anchors:[WebAnchor];var scroll,total:CGFloat}
        let raw:Any?=try await withCheckedThrowingContinuation { continuation in
            web.callAsyncJavaScript(script,arguments:[:],in:nil,in:.defaultClient){continuation.resume(with:$0)}
        }
        guard let str=raw as? String else{throw Problem("无法读取网页布局")}
        let result=try JSONDecoder().decode(ResultLayout.self,from:Data(str.utf8))
        return (result.anchors,result.scroll,result.total)
    }
}
