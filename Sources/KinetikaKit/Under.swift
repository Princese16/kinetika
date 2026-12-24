import AppKit
import KinetikaCore
import ScreenCaptureKit
import Vision

/// What is under the user's mouse. Looked at only when the words point at it ("this", "here"); the picture is not sent anywhere.
public enum Under {
    /// `points`: places from the top left corner of the screen.
    /// What is under the mouse now, quickly and without a picture: not only in windows but also in the menu bar, the Dock, a menu or on the desktop.
    public static func now(_ p: CGPoint) async -> Spot? {
        guard let d = display(p) else { return nil }
        var s = Spot(x: p.x, y: p.y, onScreen: share(p, d))
        if let i = Bar.at(p) {
            let dock = NSRunningApplication(processIdentifier: i.pid)?.bundleIdentifier == "com.apple.dock"
            s.app = dock ? "Dock" : "menu bar"; s.what = (dock ? "icon in the Dock: " : "icon at the top right of the screen: ") + i.name
            return s
        }
        // An open menu or the menu bar of the app itself at the top.
        if let (e, pid) = Bar.under(p), pid != getpid(), let role = AX.string(e, kAXRoleAttribute), [kAXMenuItemRole, kAXMenuBarItemRole, kAXMenuBarRole].contains(role), let app = NSRunningApplication(processIdentifier: pid), !Risk.isForbidden(bundleID: app.bundleIdentifier ?? "") {
            s.app = app.localizedName ?? ""; s.bundleID = app.bundleIdentifier ?? ""
            s.what = (role == kAXMenuItemRole ? "menu item " : "menu bar at the top of the screen ") + (AX.string(e, kAXTitleAttribute) ?? "")
            return s
        }
        if let w = await look([p], words: false).first { return w }
        // The content of the window of a password app is not told, and an empty place is the desktop.
        let covered = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).contains { w in
            (w[kCGWindowLayer as String] as? Int) == 0 && ((w[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) })?.contains(p) ?? false
        }
        if covered { return s }
        s.app = "Finder"; s.bundleID = "com.apple.finder"
        let n = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first.map { named(p, $0.processIdentifier) } ?? ""
        s.what = "the desktop" + (n.isEmpty ? "" : ": " + n)
        return s
    }

    public static func look(_ points: [CGPoint], words: Bool = true) async -> [Spot] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let windows = list.compactMap { w -> (pid: pid_t, frame: CGRect)? in
            guard (w[kCGWindowLayer as String] as? Int) == 0, let p = w[kCGWindowOwnerPID as String] as? pid_t, p != getpid(), let b = w[kCGWindowBounds as String] as? NSDictionary, let f = CGRect(dictionaryRepresentation: b) else { return nil }
            return (p, f)
        }
        var out: [Spot] = []
        for p in points {
            guard let w = windows.first(where: { $0.frame.contains(p) }), let app = NSRunningApplication(processIdentifier: w.pid), !Risk.isForbidden(bundleID: app.bundleIdentifier ?? "") else { continue }
            var s = Spot(x: p.x, y: p.y, app: app.localizedName ?? "", bundleID: app.bundleIdentifier ?? "", inWindow: share(p, w.frame))
            if let d = display(p) { s.onScreen = share(p, d) }
            s.what = named(p, w.pid)
            if words { s.word = await word(p) ?? "" }
            out.append(s)
        }
        return out
    }

    private static func share(_ p: CGPoint, _ f: CGRect) -> [Int] { [Int((p.x - f.minX) / max(1, f.width) * 1000), Int((p.y - f.minY) / max(1, f.height) * 1000)] }
    private static func display(_ p: CGPoint) -> CGRect? {
        var id = CGDirectDisplayID(), n: UInt32 = 0
        return CGGetDisplaysWithPoint(p, 1, &id, &n) == .success && n > 0 ? CGDisplayBounds(id) : nil
    }

    /// What the app itself says about that place.
    private static func named(_ p: CGPoint, _ pid: pid_t) -> String {
        let a = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(a, 0.4)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(a, Float(p.x), Float(p.y), &hit) == .success, var e = hit else { return "" }
        for _ in 0..<3 {
            if AX.string(e, kAXSubroleAttribute) == kAXSecureTextFieldSubrole { return "password field" }
            let kind = AX.string(e, kAXRoleDescriptionAttribute) ?? ""
            let name = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXFilenameAttribute].lazy.compactMap { AX.raw(e, $0).map(AX.text) }.map(Text.collapse).first { !$0.isEmpty }
            if let name { return (kind.isEmpty ? "" : kind + " ") + Text.clip(name, 220) }
            guard let up = AX.element(e, kAXParentAttribute), let f = AX.frame(up), f.height < 260 else { return "" }
            e = up
        }
        return ""
    }

    /// The word under the mouse, read from a small piece of the screen.
    static func word(_ p: CGPoint) async -> String? {
        guard AXScreen.canSee, let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true), let d = content.displays.first(where: { $0.frame.contains(p) }) else { return nil }
        let area = CGRect(x: p.x - 260, y: p.y - 26, width: 520, height: 52).intersection(d.frame)
        let c = SCStreamConfiguration()
        c.sourceRect = area.offsetBy(dx: -d.frame.minX, dy: -d.frame.minY)
        c.width = Int(area.width * 2); c.height = Int(area.height * 2); c.showsCursor = false
        let hide = content.applications.filter { $0.processID == getpid() || Risk.isForbidden(bundleID: $0.bundleIdentifier) }
        guard let i = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: d, excludingApplications: hide, exceptingWindows: []), configuration: c) else { return nil }
        return await word(in: i, at: CGPoint(x: (p.x - area.minX) / area.width, y: (p.y - area.minY) / area.height))
    }

    /// `at`: in parts from the top left corner.
    public static func word(in image: CGImage, at: CGPoint) async -> String? {
        await Task.detached(priority: .userInitiated) {
            let q = VNRecognizeTextRequest()
            q.recognitionLevel = .accurate
            q.usesLanguageCorrection = false
            try? VNImageRequestHandler(cgImage: image).perform([q])
            let h = CGPoint(x: at.x, y: 1 - at.y)
            for o in q.results ?? [] where o.boundingBox.insetBy(dx: -0.01, dy: -0.12).contains(h) {
                guard let t = o.topCandidates(1).first else { continue }
                var i = t.string.startIndex
                while i < t.string.endIndex {
                    guard let a = t.string[i...].firstIndex(where: { !$0.isWhitespace }) else { break }
                    let b = t.string[a...].firstIndex(where: \.isWhitespace) ?? t.string.endIndex
                    if let r = try? t.boundingBox(for: a..<b)?.boundingBox, r.minX - 0.006 <= h.x, h.x <= r.maxX + 0.006 {
                        let w = t.string[a..<b].trimmingCharacters(in: .punctuationCharacters)
                        return w.count > 1 ? w : nil
                    }
                    i = b
                }
            }
            return nil
        }.value
    }
}
