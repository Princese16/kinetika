import AppKit
import WebKit

/// A test window with the real YouTube page: without an account, without sound, and its memory is only temporary.
final class WatchWindow: NSObject {
    /// A window with its own keys, as in a browser.
    final class Frame: NSWindow {
        var keys: (String) -> Bool = { _ in false }
        override func performKeyEquivalent(with e: NSEvent) -> Bool { e.modifierFlags.contains(.command) && keys(e.charactersIgnoringModifiers ?? "") || super.performKeyEquivalent(with: e) }
    }
    let window = Frame(contentRect: CGRect(x: 0, y: 0, width: 1240, height: 800), styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private let address = NSTextField(frame: CGRect(x: 300, y: 770, width: 640, height: 24))
    private var timer: Timer?
    private var web: WKWebView!, watching: [NSKeyValueObservation] = []
    init(_ url: String) {
        super.init()
        window.title = "YouTube"; window.isReleasedWhenClosed = false
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        c.mediaTypesRequiringUserActionForPlayback = []
        // Unnecessary cookies are refused and the sound is off.
        c.userContentController.addUserScript(WKUserScript(source: "document.cookie='SOCS=CAI;domain=.youtube.com;path=/;secure';setInterval(()=>document.querySelectorAll('video').forEach(v=>v.muted=true),50)", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1240, height: 764), configuration: c)
        web.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
        window.contentView?.addSubview(web)
        address.setAccessibilityIdentifier("WEB_BROWSER_ADDRESS_AND_SEARCH_FIELD"); address.target = self; address.action = #selector(go)
        (address.cell as? NSTextFieldCell)?.sendsActionOnEndEditing = false
        window.contentView?.addSubview(address)
        window.keys = { [unowned self] k in
            if k == "l" { window.makeFirstResponder(address); address.currentEditor()?.selectAll(nil); return true }
            return k == "t"
        }
        watching = [web.observe(\.title) { [window] w, _ in MainActor.assumeIsolated { window.title = w.title ?? "" } },
                    web.observe(\.url) { [address] w, _ in MainActor.assumeIsolated { address.stringValue = w.url?.absoluteString ?? "" } }]
        let k = HTTPCookie(properties: [.name: "SOCS", .value: "CAI", .domain: ".youtube.com", .path: "/", .secure: "TRUE"])!
        // The language of the page, to check the names of its buttons in it.
        if let l = ProcessInfo.processInfo.environment["KINETIKA_PAGE_LANGUAGE"], let p = HTTPCookie(properties: [.name: "PREF", .value: "hl=" + l, .domain: ".youtube.com", .path: "/", .secure: "TRUE"]) { c.websiteDataStore.httpCookieStore.setCookie(p) }
        c.websiteDataStore.httpCookieStore.setCookie(k) { [web] in web?.load(URLRequest(url: URL(string: url)!)) }
        window.center()
        // The real mouse stays beside the window, or over the place where nothing is.
        if let s = NSScreen.main?.visibleFrame, let k = ["--beside", "--over"].first(where: ProcessInfo.processInfo.arguments.contains) {
            let at = NSEvent.mouseLocation, w = window.frame.width
            let x = k == "--over" ? at.x - w + 40 : at.x + 20 + w < s.maxX ? at.x + 20 : at.x - w - 20
            window.setFrameOrigin(NSPoint(x: k == "--over" ? min(max(x, s.minX), s.maxX - w) : x, y: k == "--over" ? min(max(at.y - 300, s.minY), s.maxY - window.frame.height) : window.frame.minY))
        }
        // The window is placed so that the real mouse, which does not move, is over the given place of it.
        if let m = ProcessInfo.processInfo.arguments.dropFirst(4).first?.split(separator: ",").compactMap({ Double($0) }), m.count == 2 {
            let at = NSEvent.mouseLocation; window.setFrameOrigin(NSPoint(x: at.x - m[0], y: at.y - window.frame.height + m[1]))
        }
        // The check asks for a photo of a part of this window: only its own contents, without recording the screen.
        guard let ask = ProcessInfo.processInfo.arguments.dropFirst(3).first else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.015, repeats: true) { [weak self] _ in MainActor.assumeIsolated {
            guard let self, let t = try? String(contentsOfFile: ask, encoding: .utf8) else { return }
            try? FileManager.default.removeItem(atPath: ask)
            let n = t.split(separator: ",").compactMap { Double($0) }
            guard n.count == 4, let screen = NSScreen.screens.first else { return }
            let r = self.web.convert(self.window.convertFromScreen(CGRect(x: n[0], y: screen.frame.maxY - n[1] - n[3], width: n[2], height: n[3])), from: nil), c = WKSnapshotConfiguration()
            c.rect = r; c.afterScreenUpdates = false
            self.web.takeSnapshot(with: c) { i, _ in
                guard let t = i?.tiffRepresentation, let p = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) else { return }
                try? p.write(to: URL(fileURLWithPath: ask + ".png"), options: .atomic)
            }
        } }
    }
    @objc private func go() {
        let s = address.stringValue
        if let u = URL(string: s.hasPrefix("http") ? s : "https://" + s) { web.load(URLRequest(url: u)) }
        window.makeFirstResponder(web)
    }
}
