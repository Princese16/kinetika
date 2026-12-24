import AppKit
import WebKit

/// A test table that behaves like Excel in a browser: the cells are drawn and can be reached only through the Name Box and the clipboard, and the cursor sometimes gets stuck in the address field.
final class SheetWindow: NSObject, WKScriptMessageHandler {
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1100, height: 640), styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private let out: String?
    private var web: WKWebView?

    init(out: String?) {
        self.out = out
        super.init()
        window.title = "Kinetika test.xlsx"
        window.isReleasedWhenClosed = false
        let c = WKWebViewConfiguration()
        c.userContentController.add(self, name: "say")
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1100, height: 640), configuration: c)
        web.loadHTMLString(Self.page, baseURL: URL(string: "https://excel.cloud.microsoft/test"))
        window.contentView = web
        self.web = web
        window.center()
    }
    func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage) { guard let out, let s = m.body as? String else { return }
        try? s.write(toFile: out, atomically: true, encoding: .utf8)
        web?.takeSnapshot(with: nil) { i, _ in if let t = i?.tiffRepresentation, let p = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) { try? p.write(to: URL(fileURLWithPath: out + ".png")) } }
    }

    private static let page = """
    <meta charset=utf-8><style>body{font:12px -apple-system;margin:0}#g{position:absolute;top:70px;left:0;border-collapse:collapse}#g td{border:1px solid #ddd;width:62px;height:18px;overflow:hidden;white-space:nowrap;max-width:62px}.s{background:#d6f0dd}.b{font-weight:bold}#i{position:absolute;top:68px;left:0;width:1000px;height:8px;opacity:.01;overflow:hidden}</style>
    <button id=bold>Bold</button><button id=rows>Delete Rows</button><button id=un>Undo</button><button>Insert</button><button id=fm aria-haspopup=menu>Format</button><div id=mm role=menu hidden style="position:absolute;top:22px;left:300px;background:#fff;z-index:9"><div role=menuitem tabindex=0>Row Height</div><div role=menuitem tabindex=0 id=af>AutoFit Column Width</div></div><br>
    <input id=n role=combobox aria-label="Name Box" value=A1 size=10> <div id=f role=textbox aria-label="formula bar" contenteditable style="display:inline-block;width:500px;border:1px solid #ccc">&nbsp;</div>
    <div id=i role=textbox aria-label="grid" contenteditable></div><table id=g aria-hidden=true></table>
    <div id=dl role=dialog tabindex=0 hidden aria-label="There's a problem with this formula" style="position:absolute;top:200px;left:300px;background:#fff;border:1px solid;padding:30px;z-index:9">There's a problem with this formula</div><input type=radio checked aria-label="Worksheet Sheet1" style="position:absolute;top:610px">
    <script>
    const d={},bold={},css={};let s=[1,1,1,1],e=false,home=1,nav=0,big=0,log=[],undo=[];
    const L=c=>{let r='';while(c>0){r=String.fromCharCode(65+(c-1)%26)+r;c=Math.floor((c-1)/26)}return r},C=l=>[...l].reduce((a,x)=>a*26+x.charCodeAt(0)-64,0);
    const num=v=>{const m=String(v).replace(/\\s/g,'').replace(',','.');return m!==''&&!isNaN(m)?+m:null};
    const val=(k)=>{const v=d[k]||'';if(!v.startsWith('='))return num(v)!=null?String(num(v)).replace('.',','):v;
      try{let x=v.slice(1).toUpperCase();if(/\\([^()]*,[^()]*\\)/.test(x))return v;x=x.replace(/(SUM|AVERAGE|MAX|MIN)\\(([A-Z]+)(\\d+):([A-Z]+)(\\d+)\\)/g,(_,f,a,b,c,e)=>{let l=[];for(let r=+b;r<=+e;r++)for(let q=C(a);q<=C(c);q++){const z=num(val(L(q)+r));if(z!=null)l.push(z)}return f=='SUM'||f=='SUMX'?l.reduce((p,q)=>p+q,0):f=='AVERAGE'?l.reduce((p,q)=>p+q,0)/l.length:f=='MAX'?Math.max(...l):Math.min(...l)});
      x=x.replace(/([A-Z]+)(\\d+)/g,(m)=>num(val(m))??0);x=x.replace(/ROUND\\(([^;]*);(\\d)\\)/g,(_,q,w)=>Math.round(eval(q)*10**w)/10**w);if(/[A-Z]/.test(x))return'#NAME?';return String(Math.round(eval(x)*100)/100).replace('.',',')}catch(_){return'#VALUE!'}};
    const draw=()=>{let h='';for(let r=1;r<=28;r++){h+='<tr>';for(let c=1;c<=16;c++){const k=L(c)+r;h+='<td class="'+(c>=s[0]&&c<=s[2]&&r>=s[1]&&r<=s[3]?'s ':'')+(bold[k]?'b':'')+'" style="'+(css[k]||'')+'">'+val(k).replace(/</g,'')+'</td>'}h+='</tr>'}g.innerHTML=h;
      const o={};for(const k in d)if(d[k])o[k]=[d[k],val(k)];webkit.messageHandlers.say.postMessage(JSON.stringify({cells:o,bold:Object.keys(bold),look:Object.keys(css).filter(k=>/background/.test(css[k])),log:log.slice(-400)}))};
    const pick=(c,r,c2,r2)=>{s=[c,r,c2??c,r2??r];n.value=L(c)+r;f.textContent=d[L(c)+r]||'\\u00a0';draw()};
    const save=()=>{undo.push(JSON.stringify(d))};
    const done=()=>{if(e&&/^=.*\\([^()]*,[^()]*\\)/.test(i.textContent)){e=false;i.textContent='';log.push('wrong separator');dl.hidden=false;dl.focus();return false}if(e){save();d[L(s[0])+s[1]]=i.textContent;e=false}i.textContent=''};
    n.onkeydown=x=>{if(x.key=='Escape'){setTimeout(()=>i.focus(),20);return}if(x.key!='Enter')return;x.preventDefault();const t=n.value.toUpperCase().split('!').pop(),m=t.match(/^([A-Z]*)(\\d*)(?::([A-Z]*)(\\d*))?$/);if(!m){log.push('bad address '+t);return}
      const whole=t.includes(':');nav++;const stuck=nav%2==0;setTimeout(()=>{pick(m[1]?C(m[1]):1,+m[2]||1,m[3]?C(m[3]):(whole?16384:null),+m[4]||(whole?1048576:null));home=s[0];if(stuck)n.select();else i.focus()},35)};
    n.onfocus=()=>{done()};
    i.onkeydown=x=>{const k=x.key;if(x.metaKey){if(k=='z'&&undo.length){for(const q in d)delete d[q];Object.assign(d,JSON.parse(undo.pop()));draw();x.preventDefault()}if(k=='b'){for(let r=s[1];r<=Math.min(s[3],200);r++)for(let c=s[0];c<=Math.min(s[2],50);c++)bold[L(c)+r]=1;draw();x.preventDefault()}return}
      if(k=='Tab'){x.preventDefault();if(done()===false)return;pick(s[0]+1,s[1])}
      else if(k=='Enter'){x.preventDefault();if(done()===false)return;pick(home,s[1]+1)}
      else if(k=='Escape'){x.preventDefault();e=false;i.textContent=''}
      else if(k.startsWith('Arrow')&&!e){x.preventDefault();pick(Math.max(1,s[0]+(k=='ArrowRight')-(k=='ArrowLeft')),Math.max(1,s[1]+(k=='ArrowDown')-(k=='ArrowUp')));home=s[0]}
      else if((k=='Delete'||k=='Backspace')&&!e){x.preventDefault();save();for(const q in d){const m=q.match(/([A-Z]+)(\\d+)/);if(C(m[1])>=s[0]&&C(m[1])<=s[2]&&+m[2]>=s[1]&&+m[2]<=s[3])delete d[q]}draw()}};
    i.oninput=x=>{if(!e){e=true}
      const t=i.textContent;if(x.inputType=='insertText'&&t&&!/^[=\\d]/.test(t))for(let r=s[1]-1;r>0&&r>s[1]-40;r--){const v=d[L(s[0])+r];if(!v)break;if(v.length>t.length&&v.toLowerCase().startsWith(t.toLowerCase())){i.textContent=t+v.slice(t.length);const z=document.createRange();z.setStart(i.firstChild,t.length);z.setEnd(i.firstChild,v.length);getSelection().removeAllRanges();getSelection().addRange(z);log.push('suggested '+v);break}}};
    const q=v=>/[\\n\\t"]/.test(v)?'"'+v.replace(/"/g,'""')+'"':v;
    document.addEventListener('copy',x=>{if(document.activeElement!==i||e)return;x.preventDefault();const c2=Math.min(s[2],s[0]+60),r2=Math.min(s[3],s[1]+1600),z=(c2-s[0]+1)*(r2-s[1]+1);if(z>500&&big++%3!=2){x.clipboardData.setData('text/plain','Retrieving data. Wait a few seconds and try to cut or copy again.');log.push('wait');return}
      let o=[];for(let r=s[1];r<=r2;r++){let l=[];for(let c=s[0];c<=c2;c++)l.push(q(val(L(c)+r)));o.push(l.join('\\t'))}x.clipboardData.setData('text/plain',o.join('\\r\\n'))});
    i.addEventListener('paste',x=>{x.preventDefault();const t=x.clipboardData.getData('text/plain'),h=x.clipboardData.getData('text/html');save();log.push(h?'pasted with looks':'pasted');const c0=s[0],r0=s[1];let w=0,rows=t.split('\\n');if(h){const p=new DOMParser().parseFromString(h,'text/html');rows=[...p.querySelectorAll('tr')].map((tr,a)=>[...tr.children].map((td,b)=>{css[L(c0+b)+(r0+a)]=(td.getAttribute('style')||'');return td.textContent}).join('\\t'))}setTimeout(()=>{rows.forEach((l,a)=>l.split('\\t').forEach((v,b)=>{w=Math.max(w,b);d[L(c0+b)+(r0+a)]=v.replace(/^"|"$/g,'')}));pick(c0,r0,c0+w,r0+rows.length-1)},60)});
    bold_=()=>{for(let r=s[1];r<=Math.min(s[3],200);r++)for(let c=s[0];c<=Math.min(s[2],50);c++)bold[L(c)+r]=1;draw();i.focus()};document.getElementById('bold').onclick=bold_;
    dl.onkeydown=x=>{if(x.key=='Escape'){dl.hidden=true;i.focus()}};
    fm.onclick=()=>{mm.hidden=!mm.hidden};af.onclick=()=>{mm.hidden=true;log.push('width '+s.join(','));g.querySelectorAll('td').forEach(t=>t.style.maxWidth='none');i.focus()};
    un.onclick=()=>{if(undo.length){for(const q in d)delete d[q];Object.assign(d,JSON.parse(undo.pop()));draw()}i.focus()};
    rows.onclick=()=>{save();const a=s[1],b=s[3],o={};for(const k in d){const m=k.match(/([A-Z]+)(\\d+)/),r=+m[2];if(r>=a&&r<=b)continue;o[m[1]+(r>b?r-(b-a+1):r)]=d[k]}for(const k in d)delete d[k];Object.assign(d,o);log.push('deleted rows '+a+'-'+b);draw();i.focus()};
    for(const [k,v] of Object.entries(START))d[k]=v;pick(1,1);i.focus();
    </script>
    """.replacingOccurrences(of: "START", with: start)

    /// `--filled`: the sheet already has something in it.
    private static var start: String {
        guard CommandLine.arguments.contains("--filled") else { return "{}" }
        return #"{"A1":"Product","B1":"Amount","C1":"Price","A2":"Apples","B2":"3","C2":"1,2","A3":"Milk","B3":"2","C3":"1,5","A4":"Bread","B4":"1","C4":"2,1","A5":"Cheese","B5":"1","C5":"6,9"}"#
    }
}
