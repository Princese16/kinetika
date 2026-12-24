import AppKit
import WebKit

/// The test window for the mouse: dragging, double and right clicks, formatting text, putting in a picture. What happened is written at the bottom.
final class MouseWindow: NSObject, WKScriptMessageHandler {
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 720, height: 560), styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private let status = NSTextField(labelWithString: "Happened:")
    private var said: [String] = []

    func log(_ s: String) { said.append(s); status.stringValue = "Happened: " + said.suffix(6).joined(separator: "; ") }

    override init() {
        super.init()
        window.title = "Mouse test"
        window.isReleasedWhenClosed = false
        let v = Flipped(frame: CGRect(x: 0, y: 0, width: 720, height: 560))
        window.contentView = v

        let scroll = NSScrollView(frame: CGRect(x: 16, y: 12, width: 330, height: 110))
        let text = Letter(frame: CGRect(x: 0, y: 0, width: 330, height: 110))
        text.isRichText = true; text.importsGraphics = true; text.font = .systemFont(ofSize: 14)
        text.string = "Hello, we meet tomorrow at 6 pm by the river. If it rains tomorrow, we go to the cinema."
        text.setAccessibilityLabel("Letter")
        scroll.documentView = text; scroll.borderType = .lineBorder; scroll.hasVerticalScroller = true
        v.addSubview(scroll)

        let slider = NSSlider(value: 20, minValue: 0, maxValue: 100, target: self, action: #selector(slid))
        slider.frame = CGRect(x: 366, y: 12, width: 330, height: 24); slider.setAccessibilityLabel("Volume"); slider.isContinuous = false
        v.addSubview(slider)

        let box = Tile("Card", CGRect(x: 366, y: 56, width: 100, height: 60)) { [weak self] s in self?.log(s) }
        let bin = Column("Done", CGRect(x: 560, y: 50, width: 136, height: 72)) { [weak self] s in self?.log(s) }
        v.addSubview(box); v.addSubview(bin)

        let c = WKWebViewConfiguration()
        c.userContentController.add(self, name: "say")
        let web = WKWebView(frame: CGRect(x: 16, y: 136, width: 688, height: 370), configuration: c)
        web.loadHTMLString("""
        <meta charset=utf-8><style>body{font:14px -apple-system;margin:10px}#e{border:1px solid #999;min-height:60px;padding:6px}.c{display:inline-block;width:150px;min-height:90px;background:#e4e8ec;margin:8px;padding:6px;vertical-align:top}.k{background:#fff;padding:8px;border:1px solid #888}</style>
        <p id=p>This sentence cannot be changed, but it can be selected with the mouse.</p>
        <div id=e contenteditable role=textbox aria-multiline=true aria-label="Letter on the page">Hello Emma! See you on Friday at 10:30 in the cafe.</div>
        <div class=c id=a>To do<div class=k id=k draggable=true>Task A</div></div><div class=c id=b>Finished</div>
        <canvas id=v width=220 height=90 style="background:#fafafa;border:1px solid #888"></canvas>
        <script>
        const say=s=>webkit.messageHandlers.say.postMessage(s);
        k.ondragstart=e=>e.dataTransfer.setData('text','k');
        b.ondragover=e=>e.preventDefault(); b.ondrop=e=>{e.preventDefault();b.append(k);say('dragged on the page')};
        k.ondblclick=()=>say('double on the page');
        e.onpaste=x=>{const f=[...x.clipboardData.items].find(i=>i.type.startsWith('image/'));if(f)say('picture on the page')};
        let d=false,n=0;v.onmousedown=()=>{d=true;n=0};onmousemove=()=>{if(d)n++};onmouseup=()=>{if(d)say('line '+(n>5?'drawn':'too short'));d=false};
        e.onkeydown=x=>{const c={b:'bold',i:'italic',u:'underline'}[x.key];if(x.metaKey&&c){x.preventDefault();document.execCommand(c)}};
        document.addEventListener('mouseup',()=>{const s=getSelection().toString();if(s&&p.contains(getSelection().anchorNode))say('selected '+s)});
        </script>
        """, baseURL: nil)
        v.addSubview(web)

        status.frame = CGRect(x: 16, y: 520, width: 688, height: 24)
        v.addSubview(status)
        window.center()
    }
    @objc func slid(_ s: NSSlider) { log("volume \(Int(s.doubleValue))") }
    func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage) { log("\(m.body)") }
}

/// The field of a letter: ⌘B, ⌘I and ⌘U work as in Mail or TextEdit.
private final class Letter: NSTextView {
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard window?.firstResponder === self, e.modifierFlags.contains(.command), let s = textStorage, let k = e.charactersIgnoringModifiers else { return super.performKeyEquivalent(with: e) }
        let r = selectedRange()
        guard r.length > 0, ["b", "i", "u"].contains(k) else { return super.performKeyEquivalent(with: e) }
        if k == "u" { s.addAttribute(.underlineStyle, value: 1, range: r) } else if let f = s.attribute(.font, at: r.location, effectiveRange: nil) as? NSFont {
            let t: NSFontTraitMask = k == "b" ? .boldFontMask : .italicFontMask, on = NSFontManager.shared.traits(of: f).contains(t)
            s.addAttribute(.font, value: on ? NSFontManager.shared.convert(f, toNotHaveTrait: t) : NSFontManager.shared.convert(f, toHaveTrait: t), range: r)
        }
        return true
    }
}

private final class Flipped: NSView { override var isFlipped: Bool { true } }

/// A card that can be dragged, double-clicked and right-clicked.
private final class Tile: NSView, NSDraggingSource {
    let name: String, say: (String) -> Void
    init(_ n: String, _ f: CGRect, _ s: @escaping (String) -> Void) {
        name = n; say = s
        super.init(frame: f)
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(n)
        let m = NSMenu()
        for t in ["Rename", "Copy link", "Move to trash"] { let i = NSMenuItem(title: t, action: #selector(chosen), keyEquivalent: ""); i.target = self; m.addItem(i) }
        menu = m
    }
    required init?(coder: NSCoder) { nil }
    @objc func chosen(_ i: NSMenuItem) { say("menu " + i.title) }
    override func draw(_ r: NSRect) { NSColor.systemYellow.setFill(); bounds.fill(); (name as NSString).draw(at: CGPoint(x: 10, y: 20), withAttributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.black]) }
    override func mouseDown(with e: NSEvent) { if e.clickCount == 2 { say("double") } }
    override func mouseDragged(with e: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: name as NSString)
        item.setDraggingFrame(bounds, contents: NSImage(size: bounds.size, flipped: false) { r in NSColor.systemYellow.withAlphaComponent(0.6).setFill(); r.fill(); return true })
        beginDraggingSession(with: [item], event: e, source: self)
    }
    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { c == .withinApplication ? .move : [] }
}

private final class Column: NSView {
    let name: String, say: (String) -> Void
    init(_ n: String, _ f: CGRect, _ s: @escaping (String) -> Void) {
        name = n; say = s
        super.init(frame: f)
        registerForDraggedTypes([.string])
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(n)
    }
    required init?(coder: NSCoder) { nil }
    override func draw(_ r: NSRect) { NSColor.systemGray.withAlphaComponent(0.3).setFill(); bounds.fill(); (name as NSString).draw(at: CGPoint(x: 10, y: 26), withAttributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.labelColor]) }
    override func draggingEntered(_ s: any NSDraggingInfo) -> NSDragOperation { .move }
    override func performDragOperation(_ s: any NSDraggingInfo) -> Bool { say("dragged"); return true }
}
