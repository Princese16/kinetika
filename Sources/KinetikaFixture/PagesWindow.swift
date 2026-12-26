import AppKit
import WebKit

/// A window with two invented pages and no network. The second one opens when the check asks for it.
@MainActor final class PagesWindow: NSObject {
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 760, height: 560), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    private let web = WKWebView(frame: .zero)
    private var watching: NSKeyValueObservation?

    override init() {
        super.init()
        window.isReleasedWhenClosed = false
        window.contentView = web
        window.center()
        watching = web.observe(\.title) { [window] w, _ in MainActor.assumeIsolated { window.title = w.title ?? "" } }
        load("Soup of the day", "https://recipes.example/soup")
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(next), name: .init((Bundle.main.bundleIdentifier ?? "") + ".next"), object: nil)
    }
    @objc private func next() { load("Fish in the oven", "https://recipes.example/fish") }
    private func load(_ title: String, _ address: String) {
        let rows = (1...80).map { "<p>Step \($0): stir and wait.</p>" }.joined()
        web.loadHTMLString("<title>\(title)</title><h1>\(title)</h1>" + rows, baseURL: URL(string: address))
    }
}
