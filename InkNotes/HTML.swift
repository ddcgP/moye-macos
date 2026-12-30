import SwiftUI
import WebKit
import UniformTypeIdentifiers

struct HTMLSource:Codable {
    let id:String
    let name:String
    let bytes:Data
    var assets=[String:Data]()
    var url:URL {URL(string:"inkhtml://"+id+"/index.html")!}
    init(file:URL)throws {
        id=UUID().uuidString.lowercased()
        name=file.lastPathComponent
        bytes=try Data(contentsOf:file)
        guard !bytes.isEmpty else{throw Problem("HTML 文件为空。")}
        // Package explicitly referenced local media, never enumerate the source directory.
        let dir=file.deletingLastPathComponent().resolvingSymlinksInPath()
        let pattern=try NSRegularExpression(pattern:#"(?i)(?:\b(?:src|href|poster)\s*=\s*["']|url\(\s*["']?)([^"'\r\n)]+)"#)
        var queue=[String(decoding:bytes,as:UTF8.self)],bases=[""]
        var size=0
        while let code=queue.popLast(),let base=bases.popLast(){
            let text=code as NSString
            for m in pattern.matches(in:code,range:NSRange(location:0,length:text.length)){
                let raw=text.substring(with:m.range(at:1))
                guard !raw.hasPrefix("/"),!raw.contains(":"),!raw.contains("\\"),
                      let part=raw.split(whereSeparator:{$0=="?" || $0=="#"}).first,
                      let decoded=String(part).removingPercentEncoding else{continue}
                let f=dir.appendingPathComponent(base).appendingPathComponent(decoded).standardizedFileURL.resolvingSymlinksInPath()
                guard f.path.hasPrefix(dir.path+"/"),Self.mime(f.pathExtension) != nil else{continue}
                let path=String(f.path.dropFirst(dir.path.count+1))
                guard assets[path]==nil,FileManager.default.fileExists(atPath:f.path),
                      let info=try? f.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]),info.isRegularFile==true else{continue}
                guard size+(info.fileSize ?? 0)<=64*1024*1024,assets.count<1000 else{throw Problem("本地网页附件过大，请先精简后导入。")}
                let data=try Data(contentsOf:f);assets[path]=data;size+=data.count
                if f.pathExtension.lowercased()=="css" {queue.append(String(decoding:data,as:UTF8.self));bases.append((path as NSString).deletingLastPathComponent)}
            }
        }
    }
    static func mime(_ ext:String)->String? {
        ["css":"text/css","js":"text/javascript","woff2":"font/woff2","woff":"font/woff","ttf":"font/ttf","otf":"font/otf","png":"image/png","jpg":"image/jpeg","jpeg":"image/jpeg","svg":"image/svg+xml","webp":"image/webp","gif":"image/gif","avif":"image/avif"][ext.lowercased()]
    }
}

final class LocalHTMLHandler:NSObject,WKURLSchemeHandler {
    var document:HTMLSource?
    func webView(_ webView:WKWebView,start task:WKURLSchemeTask){
        guard let url=task.request.url,let source=document,url.host==source.id else{task.didFailWithError(URLError(.fileDoesNotExist));return}
        let path=String(url.path.dropFirst())
        let data:Data,mime:String
        if path=="index.html" {data=source.bytes;mime=String(data:data,encoding:.utf8) == nil ? "text/html" : "text/html; charset=utf-8"}
        else if let item=source.assets[path],let type=HTMLSource.mime(url.pathExtension){data=item;mime=type}
        else{task.didFailWithError(URLError(.fileDoesNotExist));return}
        let policy="default-src 'none'; img-src inkhtml: data: blob:; font-src inkhtml: data:; style-src inkhtml: 'unsafe-inline'; script-src inkhtml: 'unsafe-inline'; form-action 'none'; base-uri 'none'"
        guard let response=HTTPURLResponse(url:url,statusCode:200,httpVersion:"HTTP/1.1",headerFields:["Content-Type":mime,"Content-Security-Policy":policy]) else{task.didFailWithError(URLError(.badServerResponse));return}
        task.didReceive(response);task.didReceive(data);task.didFinish()
    }
    func webView(_ webView:WKWebView,stop task:WKURLSchemeTask){}
}

extension WebReader {
    func openLocal(_ source:HTMLSource){
        local.document=source;address=source.url.absoluteString;ready=false;loading=true;message=""
        web.load(URLRequest(url:source.url))
    }
    func importHTML(_ file:URL,_ folder:String) async throws ->Note {
        let source=try await Task.detached{try HTMLSource(file:file)}.value
        openLocal(source)
        for _ in 0..<300 {
            try Task.checkCancellation()
            if ready {break}
            if !loading {throw Problem(message.isEmpty ? "无法打开 HTML。" : message)}
            try await Task.sleep(nanoseconds:100_000_000)
        }
        guard ready else{web.stopLoading();throw Problem("HTML 载入超时。")}
        _=try? await web.inkScript("await document.fonts.ready;return true")
        try await Task.sleep(nanoseconds:240_000_000)
        var result=try await capture(full:true,folder:folder)
        if (web.title ?? "").isEmpty {result.title=file.deletingPathExtension().lastPathComponent}
        return result
    }
}

extension Library {
    func importLocalHTML(_ url:URL,folder:String,into:UUID?=nil,after:UUID?=nil,completed:((Int)->Void)?=nil){
        status="正在载入 "+url.lastPathComponent
        Task { @MainActor in
            let access=url.startAccessingSecurityScopedResource()
            defer {if access{url.stopAccessingSecurityScopedResource()}}
            do{
                let reader=WebReader()
                let n=try await reader.importHTML(url,folder)
                if let into,let after {
                    guard let i=db.notes.firstIndex(where:{$0.id==into && !$0.deleted}),
                          let page=db.notes[i].pages.firstIndex(where:{$0.id==after}) else{throw Problem("目标页已经移除，未插入网页。")}
                    db.notes[i].insertWeb(n,at:page+1)
                    db.notes[i].modified=Date();changed()
                    if current==into {completed?(page+1)}
                }else{add(n)}
                save()
            }catch{status="HTML 导入失败";problem=error.localizedDescription}
        }
    }
}
extension Note {
    mutating func insertWeb(_ n:Note,at index:Int){
        pages.insert(contentsOf:n.pages,at:index)
        if let sources=n.html {html=(html ?? [:]).merging(sources){old,_ in old}}
        if let record=n.research {research=[research,record].compactMap{$0}.joined(separator:"\n\n")}
    }
}
