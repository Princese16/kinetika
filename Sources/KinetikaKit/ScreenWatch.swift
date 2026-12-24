import AppKit
import Carbon.HIToolbox
import KinetikaCore
import ScreenCaptureKit

/// While Kinetika works, it looks at a small picture of the active window a few times a second. Everything stays on this Mac.
public actor ScreenWatch {
    private var watcher = Watcher()
    private var loop: Task<Void, Never>?
    private var filter: (SCContentFilter, CGRect, Date)?
    private var asked = Date.distantPast
    public init() {}
    deinit { loop?.cancel() }

    /// Before an action: remembers how the window looks now.
    public func mark() async {
        asked = Date()
        if loop == nil { await look(); start() }
        watcher.mark()
    }

    /// What changed since `mark`. nil: it cannot be looked at.
    public func change() async -> Change? {
        guard loop != nil else { return nil }
        asked = Date()
        guard await look() else { return nil }
        return watcher.change()
    }

    /// A quick look right after an action: what changed and whether it is still moving.
    func step() async -> (Change, Bool)? {
        guard loop != nil else { return nil }
        asked = Date()
        guard await look(learn: false), let c = watcher.change() else { return nil }
        return (c, watcher.moving)
    }

    public func rest() { loop?.cancel(); loop = nil; watcher = Watcher(); filter = nil }

    private func start() {
        loop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, await self.tick() else { return }
            }
        }
    }
    private func tick() async -> Bool {
        // The job ended or got stuck: the screen is not watched for nothing.
        guard !Task.isCancelled, Date().timeIntervalSince(asked) < 45 else { rest(); return false }
        await look()
        return true
    }

    @discardableResult private func look(learn: Bool = true) async -> Bool {
        guard AXScreen.canSee, !IsSecureEventInputEnabled(), let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier, !Risk.isForbidden(bundleID: id),
              app.processIdentifier != getpid(), let w = AXScreen.window(app.processIdentifier), let f = AX.frame(w), f.width > 60, f.height > 60 else { return false }
        if filter == nil || Date().timeIntervalSince(filter!.2) > 3 || !filter!.1.contains(CGPoint(x: f.midX, y: f.midY)) {
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true),
                  let d = content.displays.first(where: { $0.frame.contains(CGPoint(x: f.midX, y: f.midY)) }) else { return false }
            let hide = content.applications.filter { $0.processID == getpid() || Risk.isForbidden(bundleID: $0.bundleIdentifier) }
            filter = (SCContentFilter(display: d, excludingApplications: hide, exceptingWindows: []), d.frame, Date())
        }
        guard let (what, screen, _) = filter else { return false }
        let part = f.intersection(screen)
        guard part.width > 60, part.height > 60 else { return false }
        let c = SCStreamConfiguration()
        c.sourceRect = part.offsetBy(dx: -screen.minX, dy: -screen.minY)
        c.width = Glance.wide * Glance.fine; c.height = Glance.high * Glance.fine
        c.scalesToFit = true; c.preservesAspectRatio = false; c.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: what, configuration: c) else { filter = nil; return false }
        let wide = c.width, high = c.height
        var px = [UInt8](repeating: 0, count: wide * high)
        let ok = px.withUnsafeMutableBytes { b -> Bool in
            guard let x = CGContext(data: b.baseAddress, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            x.draw(image, in: CGRect(x: 0, y: 0, width: wide, height: high))
            return true
        }
        guard ok else { return false }
        watcher.see(Glance(place: [Int(app.processIdentifier), Int(f.minX), Int(f.minY), Int(f.width), Int(f.height)], pixels: px), learn: learn)
        return true
    }
}
