import AppKit
import WebKit

/// A test window with the real Excalidraw page. Its memory is only temporary, so it never touches the drawings in the user's browser.
final class BoardWindow: NSObject {
    static let title = "Kinetika test board"
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1280, height: 760), styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private var timer: Timer?
    init(out: String?) {
        super.init()
        window.title = Self.title; window.isReleasedWhenClosed = false
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 760), configuration: c)
        web.load(URLRequest(url: URL(string: "https://excalidraw.com/")!))
        window.contentView = web
        window.center()
        guard let out else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { _ in
            MainActor.assumeIsolated { web.takeSnapshot(with: nil) { i, _ in if let t = i?.tiffRepresentation, let p = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) { try? p.write(to: URL(fileURLWithPath: out)) } } }
        }
    }
}
