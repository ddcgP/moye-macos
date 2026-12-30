import AppKit
import PDFKit
import UniformTypeIdentifiers
extension Library {
    func portable(_ note:Note){
        let panel=NSSavePanel()
        panel.allowedContentTypes=[.html]
        panel.nameFieldStringValue=note.name+".html"
        guard panel.runModal() == .OK, let url=panel.url else{return}
        do{try makePortable(note).write(to:url,atomically:true,encoding:.utf8)}
        catch{problem=error.localizedDescription}
    }
}
func makePortable(_ note:Note)throws -> String {
    var layers=note
    for i in layers.pages.indices {
        layers.pages[i].strokes=[]
        if layers.pages[i].blocks==nil {layers.pages[i].text=""}
    }
    let doc=PDFDocument(data:try renderPDF(layers))
    var backgrounds=[String]()
    for i in note.pages.indices {
        guard let p=doc?.page(at:i) else{backgrounds.append("");continue}
        let encoded=try autoreleasepool { () throws -> String in
            let img=p.thumbnail(of:CGSize(width:1200,height:min(3600,height(p)*1.5)),for:.cropBox)
            guard let tiff=img.tiffRepresentation,let data=NSBitmapImageRep(data:tiff)?.representation(using:.jpeg,properties:[.compressionFactor:0.82]) else{throw Problem("无法生成跨端预览。")}
            return data.base64EncodedString()
        }
        backgrounds.append(encoded)
    }
    let payload=try JSONEncoder().encode(Archive(folders:note.folder.isEmpty ? [] : [note.folder],notes:[note])).base64EncodedString()
    let images=try JSONEncoder().encode(backgrounds)
    return #"""
<!doctype html><html lang="zh"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>墨页 · 离线批注</title>
<style>
*{box-sizing:border-box}body{margin:0;background:#ededee;color:#23242a;font:15px system-ui}
header{position:sticky;top:0;background:white;padding:10px;text-align:center;box-shadow:0 2px 10px #0001}
button,select,input,textarea{padding:9px;border:0;border-radius:9px;margin:3px;background:#f3f3f6;font:inherit}
button{cursor:pointer}#save{background:#e74a28;color:white}canvas,textarea{display:block;width:min(96%,800px);margin:14px auto;background:white;box-shadow:0 2px 7px #0002}
textarea{height:95px}small{display:block;text-align:center;color:#62636a}input{width:min(42%,330px)}
</style>
<header><b>墨页</b> <input id="title"><button id="save">保存为 JSON</button><br>
<button id="prev">‹</button><span id="num"></span><button id="next">›</button>
<select id="tool"><option>阅读</option><option>钢笔</option><option>荧光笔</option></select>
<button id="undo">撤销末笔</button><button id="add">＋ 页</button></header>
<textarea placeholder="本页文字"></textarea><small>选择钢笔即可书写，阅读模式可滚动。离开前请保存并将 JSON 导回墨页。</small>
<canvas width="800"></canvas>
<script>
const db=JSON.parse(new TextDecoder().decode(Uint8Array.from(atob("\#(payload)"),c=>c.charCodeAt(0)))),images=\#(String(decoding:images,as:UTF8.self)),n=db.notes[0],q=s=>document.querySelector(s),c=q('canvas'),ctx=c.getContext('2d'),tool=q('#tool'),txt=q('textarea');
let i=0,bg=null,line=null,dirty=false;
const page=()=>n.pages[i];
function stroke(s){ctx.beginPath();ctx.lineWidth=s.size;ctx.lineJoin=ctx.lineCap='round';ctx.strokeStyle=['black','#007aff','#ff3b30','#34c759','#fc0'][s.color];ctx.globalAlpha=s.opacity??(s.marker?.32:1);
if(!s.marker && s.pressures?.length===s.points.length && s.pressures.some(p=>p>0)&&s.pressures.some(p=>Math.abs(p-.5)>.002)){
let f=s.pressures[0];for(let i=1;i<s.points.length;i++){f=.35*f+.65*s.pressures[i];ctx.lineWidth=s.size*(.3+1.7*Math.pow(f,.72));ctx.beginPath();ctx.moveTo(...s.points[i-1]);ctx.lineTo(...s.points[i]);ctx.stroke()}ctx.globalAlpha=1;return}
for(const [x,y] of s.points)ctx.lineTo(x,y);if(s.points.length===1)ctx.lineTo(s.points[0][0]+.01,s.points[0][1]);ctx.stroke();ctx.globalAlpha=1}
function draw(){ctx.fillStyle='white';ctx.fillRect(0,0,800,c.height);if(bg)ctx.drawImage(bg,0,0,800,c.height);
if(!bg&&page().ruled){ctx.fillStyle='#ddd';for(let y=82;y<c.height;y+=32)ctx.fillRect(36,y,728,1)}
let [x,y]=page().origin;ctx.fillStyle='black';ctx.font='20px system-ui';
if(!page().blocks)for(let row of page().text.split('\n')){let buf='';for(let ch of row){if(ctx.measureText(buf+ch).width>772-x){ctx.fillText(buf,x,y+23);y+=32;buf=''}buf+=ch}ctx.fillText(buf,x,y+23);y+=32}
page().strokes.forEach(stroke);if(line)stroke(line)}
function show(j){i=j;line=null;bg=null;txt.hidden=!!page().blocks;txt.style.display=page().blocks?"none":"block";txt.value=page().text;q('#num').textContent=(i+1)+' / '+n.pages.length;c.height=1131;draw()
if(images[i]){let im=new Image();im.onload=()=>{if(i===j){bg=im;c.height=Math.round(800*im.height/im.width);draw()}};im.src='data:image/jpeg;base64,'+images[i]}}
q('#title').value=n.title;q('#title').oninput=e=>{n.title=e.target.value;dirty=true}
txt.oninput=()=>{page().text=txt.value;dirty=true;draw()}
q('#prev').onclick=()=>show(Math.max(0,i-1));q('#next').onclick=()=>show(Math.min(n.pages.length-1,i+1))
q('#undo').onclick=()=>{page().strokes.pop();dirty=true;draw()}
q('#add').onclick=()=>{n.pages.push({id:'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g,k=>{let r=crypto.getRandomValues(new Uint8Array(1))[0]&15;return (k==='x'?r:r&3|8).toString(16)}),text:'',origin:[48,52],strokes:[],marked:false,ruled:false});dirty=true;show(n.pages.length-1)}
tool.onchange=()=>c.style.touchAction=tool.selectedIndex?'none':'auto'
function point(e){let r=c.getBoundingClientRect();return [(e.clientX-r.left)*800/r.width,(e.clientY-r.top)*c.height/r.height]}
c.onpointerdown=e=>{if(!tool.selectedIndex||line)return;c.setPointerCapture(e.pointerId);let m=tool.selectedIndex===2;line={color:m?4:1,size:m?18:3,marker:m,points:[point(e)]}}
c.onpointermove=e=>{if(line&&c.hasPointerCapture(e.pointerId)){line.points.push(point(e));draw()}}
c.onpointercancel=c.onpointerup=()=>{if(line){page().strokes.push(line);line=null;dirty=true;draw()}}
q('#save').onclick=()=>{n.modified=Date.now()/1000-978307200;let a=document.createElement('a');a.href=URL.createObjectURL(new Blob([JSON.stringify(db)],{type:'application/json'}));a.download=(n.title||'墨页')+'.json';a.click();setTimeout(()=>URL.revokeObjectURL(a.href),5000);dirty=false}
window.onbeforeunload=e=>{if(dirty){e.preventDefault();e.returnValue=''}};show(0)
</script></html>
"""#
}
