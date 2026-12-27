import AppKit
import SwiftUI

/// The test window for the self-check: anything can be pressed here, and nothing is sent anywhere.
@main struct FixtureApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    var body: some Scene {
        Window("TestWindow", id: "main") { FixtureView().frame(width: 460, height: 460) }.windowResizability(.contentSize)
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    private var blind: NSWindow?
    private var extra: NSWindow?
    private var mouse: MouseWindow?
    private var sheet: SheetWindow?
    private var board: BoardWindow?
    private var photo: NSWindow?
    private var video: WatchWindow?
    private var pages: PagesWindow?
    private var item: NSStatusItem?, itemFile = ""
    @objc private func chosen(_ m: NSMenuItem) { try? m.title.write(toFile: itemFile, atomically: true, encoding: .utf8) }
    func applicationDidFinishLaunching(_ n: Notification) {
        if CommandLine.arguments.contains("--vpn") {
            let w = BlindWindow(contentRect: CGRect(x: 0, y: 0, width: 350, height: 260), styleMask: [.borderless], backing: .buffered, defer: false)
            w.contentView = BlindView(frame: CGRect(x: 0, y: 0, width: 350, height: 260))
            w.center()
            blind = w
            let others = NSApp.windows.filter { $0 !== w }
            w.makeKeyAndOrderFront(nil)
            others.forEach { $0.orderOut(nil) }
        }
        if CommandLine.arguments.contains("--mouse") {
            let m = MouseWindow(), others = NSApp.windows.filter { $0 !== m.window }
            mouse = m
            m.window.makeKeyAndOrderFront(nil)
            others.forEach { $0.orderOut(nil) }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--icon"), CommandLine.arguments.count > i + 1 {
            // An icon in the bar at the top with its own menu.
            itemFile = CommandLine.arguments[i + 1]
            NSApp.setActivationPolicy(.regular)
            let s = NSStatusBar.system.statusItem(withLength: 30), m = NSMenu()
            s.button?.title = "◆"; s.button?.setAccessibilityTitle("Test icon")
            for t in ["First item", "Second item"] { let x = NSMenuItem(title: t, action: #selector(chosen(_:)), keyEquivalent: ""); x.target = self; m.addItem(x) }
            s.menu = m
            item = s
        }
        if let i = CommandLine.arguments.firstIndex(of: "--sheet") {
            NSApp.setActivationPolicy(.regular)
            let m = SheetWindow(out: CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : nil), others = NSApp.windows.filter { $0 !== m.window }
            sheet = m
            m.window.makeKeyAndOrderFront(nil)
            others.forEach { $0.orderOut(nil) }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--board") {
            NSApp.setActivationPolicy(.regular)
            let m = BoardWindow(out: CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : nil), others = NSApp.windows.filter { $0 !== m.window }
            board = m
            m.window.makeKeyAndOrderFront(nil)
            others.forEach { $0.orderOut(nil) }
        }
        // Two invented pages in one window: whether the answer leaves with the page.
        if CommandLine.arguments.contains("--pages") {
            NSApp.setActivationPolicy(.regular)
            let m = PagesWindow(), others = NSApp.windows.filter { $0 !== m.window }
            pages = m
            m.window.makeKeyAndOrderFront(nil)
            others.forEach { $0.orderOut(nil) }
        }
        // The real YouTube page: finding a place in a video.
        if let i = CommandLine.arguments.firstIndex(of: "--video"), CommandLine.arguments.count > i + 1 {
            NSApp.setActivationPolicy(.regular)
            let m = WatchWindow(CommandLine.arguments[i + 1]), others = NSApp.windows.filter { $0 !== m.window }
            video = m
            m.window.makeKeyAndOrderFront(nil)
            others.forEach { $0.orderOut(nil) }
        }
        // A photo in a window: whether the edge of a real thing is traced exactly.
        if let i = CommandLine.arguments.firstIndex(of: "--photo"), CommandLine.arguments.count > i + 1, let p = NSImage(contentsOfFile: CommandLine.arguments[i + 1]) {
            NSApp.setActivationPolicy(.regular)
            let others = NSApp.windows, v = NSImageView(frame: CGRect(x: 0, y: 0, width: 560, height: 560)), w = NSWindow(contentRect: v.frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            v.image = p; v.imageScaling = .scaleProportionallyUpOrDown; p.size = v.frame.size
            w.contentView = v; w.title = "Photo"; w.isReleasedWhenClosed = false; w.center(); w.makeKeyAndOrderFront(nil)
            photo = w
            others.forEach { $0.orderOut(nil) }
        }
        if CommandLine.arguments.contains("--extra") { attach() }
        NSApp.activate(ignoringOtherApps: true)
    }
    /// An invisible window attached to the main one and sticking out of it.
    private func attach(_ tries: Int = 20) {
        guard let main = NSApp.windows.first(where: { $0.title == "TestWindow" && $0.isVisible }) else {
            if tries > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.attach(tries - 1) } }
            return
        }
        let w = NSWindow(contentRect: CGRect(x: main.frame.maxX - 10, y: main.frame.minY - 50, width: 60, height: 60), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isOpaque = false; w.backgroundColor = .clear; w.ignoresMouseEvents = true
        w.setAccessibilityElement(false)
        main.addChildWindow(w, ordered: .above)
        extra = w
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
}

struct FixtureView: View {
    @State private var to = ""
    @State private var text = ""
    @State private var secret = ""
    @State private var drafts = 0
    @State private var sent = false
    @State private var list = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Kinetika self-check. This window sends nothing.").foregroundStyle(.secondary)
            HStack {
                Button("New letter") { drafts += 1 }
                Button("Send") { sent = true }
                // Only for measuring the wait after a click: a sheet is reported by the app itself.
                if CommandLine.arguments.contains("--pace") { Button("Show list") { list = true } }
            }
            Text("Drafts: \(drafts)")
            Text(sent ? "Status: sent" : "Status: not sent")
            TextField("Recipient", text: $to)
            SecureField("Password", text: $secret)
            TextEditor(text: $text).frame(height: 60).border(.separator).accessibilityLabel("Text")
            ScrollView {
                VStack(alignment: .leading) { ForEach(1..<60) { Text("Row \($0)") } }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }.padding(16).sheet(isPresented: $list) { VStack { Text("The list is open"); Button("Close list") { list = false } }.padding(40) }
    }
}

/// A window that draws everything itself, like some VPN apps, and tells other apps nothing about its buttons.
final class BlindWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class BlindView: NSView {
    private var on = false
    private var presses = 0
    private let knob = CGRect(x: 262, y: 160, width: 68, height: 68)
    override func isAccessibilityElement() -> Bool { false }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func draw(_ r: NSRect) {
        NSColor(srgbRed: 0.04, green: 0.07, blue: 0.13, alpha: 1).setFill()
        bounds.fill()
        func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat) { (s as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: NSFont.boldSystemFont(ofSize: size), .foregroundColor: NSColor.white]) }
        text("test VPN", 20, 215, 19)
        text(on ? "ON" : "OFF", 20, 165, 15)
        text("Boston", 20, 125, 24)
        text("Locations", 130, 40, 15)
        (on ? NSColor.systemGreen : .white).setFill()
        NSBezierPath(ovalIn: knob).fill()
        NSColor.black.setStroke()
        let c = CGPoint(x: knob.midX, y: knob.midY), p = NSBezierPath()
        p.appendArc(withCenter: c, radius: 18, startAngle: 120, endAngle: 60)
        p.move(to: c); p.line(to: CGPoint(x: c.x, y: c.y + 24))
        p.lineWidth = 4
        p.stroke()
    }
    override func mouseDown(with e: NSEvent) {}
    override func scrollWheel(with e: NSEvent) {
        if let i = CommandLine.arguments.firstIndex(of: "--counter"), CommandLine.arguments.count > i + 1 { try? "scrolled".write(toFile: CommandLine.arguments[i + 1] + ".s", atomically: true, encoding: .utf8) }
    }
    override func mouseUp(with e: NSEvent) {
        guard knob.contains(convert(e.locationInWindow, from: nil)) else { return }
        // For the check: how many times it was really pressed.
        if let i = CommandLine.arguments.firstIndex(of: "--counter"), CommandLine.arguments.count > i + 1 {
            presses += 1
            try? "\(presses)".write(toFile: CommandLine.arguments[i + 1], atomically: true, encoding: .utf8)
        }
        // Like a real VPN: it does not connect at once.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.on.toggle(); self.needsDisplay = true }
    }
}
