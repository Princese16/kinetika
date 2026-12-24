import AppKit
import ApplicationServices
import KinetikaCore

/// The icons of the menu bar and the Dock: they do not belong to the app whose window is in front, so they are pressed separately.
public enum Bar {
    struct Icon { var name: String, element: AXUIElement, pid: pid_t, frame: CGRect }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var last: [String] = []
    /// The names seen the last time: for the model, so that it knows what it can press.
    public static var names: [String] { lock.withLock { last } }
    /// Read in the background so that nobody has to wait.
    public static func refresh() { Task.detached(priority: .utility) { let n = icons().map(\.name); if !n.isEmpty { lock.withLock { last = n } } } }

    /// The visible icons from left to right. The windows of the bar tell their places, so not every app has to be asked.
    static func icons() -> [Icon] {
        guard AXIsProcessTrusted() else { return [] }
        let level = Int(CGWindowLevelForKey(.statusWindow))
        var out: [Icon] = []
        for w in CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [] {
            guard w[kCGWindowLayer as String] as? Int == level, let d = w[kCGWindowBounds as String] as? NSDictionary, let f = CGRect(dictionaryRepresentation: d), f.height < 60, f.width > 8, f.width < 400,
                  let (e, pid) = under(CGPoint(x: f.midX, y: f.midY)), pid != getpid(), let item = icon(e) else { continue }
            let app = NSRunningApplication(processIdentifier: pid)
            guard !Risk.isForbidden(bundleID: app?.bundleIdentifier ?? "") else { continue }
            let own = [kAXTitleAttribute, kAXDescriptionAttribute].lazy.compactMap { AX.string(item, $0) }.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            let name = Text.clip(Text.collapse(own ?? app?.localizedName ?? ""), 40)
            if !name.isEmpty, !out.contains(where: { CFEqual($0.element, item) }) { out.append(Icon(name: name, element: item, pid: pid, frame: AX.frame(item) ?? f)) }
        }
        return out.sorted { $0.frame.minX < $1.frame.minX }
    }

    private static func onBar(_ p: CGPoint) -> Bool {
        let level = Int(CGWindowLevelForKey(.statusWindow))
        return (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).contains { w in
            w[kCGWindowLayer as String] as? Int == level && ((w[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }).map { $0.height < 60 && $0.insetBy(dx: -6, dy: -6).contains(p) } ?? false
        }
    }

    static func under(_ p: CGPoint) -> (AXUIElement, pid_t)? {
        var hit: AXUIElement?, pid: pid_t = 0
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &hit) == .success, let hit, AXUIElementGetPid(hit, &pid) == .success else { return nil }
        return (hit, pid)
    }

    /// The icon in the bar that an element belongs to.
    private static func icon(_ e: AXUIElement) -> AXUIElement? {
        var e = e
        for _ in 0..<4 {
            if AX.string(e, kAXRoleAttribute) == kAXMenuBarItemRole { return AX.string(e, kAXSubroleAttribute) == "AXMenuExtra" || AX.actions(e).contains(kAXPressAction) ? e : nil }
            guard let up = AX.element(e, kAXParentAttribute) else { return nil }
            e = up
        }
        return nil
    }

    /// What is at that place: an icon of the menu bar or the Dock. nil: an ordinary window is there, and the usual protection applies to it.
    static func at(_ p: CGPoint) -> Icon? {
        guard let (e, pid) = under(p), pid != getpid() else { return nil }
        let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
        guard !Risk.isForbidden(bundleID: id) else { return nil }
        if id == "com.apple.dock" {
            guard AX.string(e, kAXRoleAttribute) == "AXDockItem", let f = AX.frame(e) else { return nil }
            return Icon(name: AX.string(e, kAXTitleAttribute) ?? "", element: e, pid: pid, frame: f)
        }
        // There are no icons outside the bar, so they are not looked for.
        guard onBar(p) else { return nil }
        return icons().first { $0.frame.insetBy(dx: -6, dy: -6).contains(p) }
    }

    /// An icon by its name, not necessarily exact.
    static func find(_ name: String) -> Icon? {
        let all = icons(), w = Text.fold(name)
        guard !w.isEmpty else { return nil }
        return all.first { Text.fold($0.name) == w } ?? all.first { Text.fold($0.name).hasPrefix(w) || w.hasPrefix(Text.fold($0.name)) } ?? all.first { Text.fold($0.name).contains(w) || w.contains(Text.fold($0.name)) }
    }
}

extension AXScreen {
    /// What opened after pressing such an icon: its menu or panel, although another app is still in front.
    struct Popped { var item: AXUIElement, pid: pid_t, before: Set<Int>, at = Date() }

    static func windows(of pid: pid_t) -> [(id: Int, frame: CGRect)] {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { w in
            guard w[kCGWindowOwnerPID as String] as? pid_t == pid, (w[kCGWindowAlpha as String] as? Double ?? 1) > 0, let n = w[kCGWindowNumber as String] as? Int, let d = w[kCGWindowBounds as String] as? NSDictionary,
                  let f = CGRect(dictionaryRepresentation: d), f.width > 60, f.height > 60 else { return nil }
            return (n, f)
        }
    }

    /// Presses the icon with the command of its own app: the mouse does not have to move, and it cannot hit another window.
    func press(_ i: Bar.Icon, right: Bool = false) -> ActionResult {
        popped = Popped(item: i.element, pid: i.pid, before: Set(Self.windows(of: i.pid).map(\.id)))
        let name = right && AX.actions(i.element).contains(kAXShowMenuAction) ? kAXShowMenuAction : kAXPressAction
        // While the menu is open, the app does not return an answer.
        AXUIElementSetMessagingTimeout(i.element, 0.4)
        defer { AXUIElementSetMessagingTimeout(i.element, 0) }
        switch AXUIElementPerformAction(i.element, name as CFString) {
        case .success, .cannotComplete: return .done
        default: popped = nil; return .failed(L("The icon does not react."))
        }
    }

    func pressBar(_ name: String) async -> ActionResult {
        guard AXIsProcessTrusted() else { return .failed(ScreenError.noPermission.localizedDescription) }
        guard let i = Bar.find(name) else { return .failed("There is no such icon in the menu bar. Icons there now: \(Bar.icons().map(\.name).joined(separator: ", ")).") }
        await point(Cue(text: Action.bar(name).brief(on: nil), at: CGPoint(x: i.frame.midX, y: i.frame.midY), taps: true))
        return Task.isCancelled ? .stale("Stopped.") : press(i)
    }

    /// The menu or panel of an icon that opened, if it is still on the screen.
    func overlay() -> (pid: pid_t, menu: AXUIElement?, window: AXUIElement?, frame: CGRect)? {
        guard let p = popped, Date().timeIntervalSince(p.at) < 180 else { return nil }
        func ok(_ m: AXUIElement) -> CGRect? { AX.frame(m).flatMap { $0.width > 20 && $0.height > 20 ? $0 : nil } }
        if let m = AX.elements(p.item, kAXChildrenAttribute).first(where: { AX.string($0, kAXRoleAttribute) == kAXMenuRole }), let f = ok(m) { return (p.pid, m, nil, f) }
        if let m = Self.openMenu(p.pid), let f = ok(m) { return (p.pid, m, nil, f) }
        guard let w = Self.windows(of: p.pid).first(where: { !p.before.contains($0.id) }) else { return nil }
        let root = AXUIElementCreateApplication(p.pid)
        AXUIElementSetMessagingTimeout(root, 0.6)
        let all = AX.elements(root, kAXWindowsAttribute) + AX.elements(root, kAXChildrenAttribute).filter { AX.string($0, kAXRoleAttribute) == kAXWindowRole }
        guard let e = all.first(where: { AX.frame($0).map { abs($0.midX - w.frame.midX) < 30 && abs($0.minY - w.frame.minY) < 40 } ?? false }) ?? AX.element(root, kAXFocusedWindowAttribute) else { return nil }
        return (p.pid, nil, e, AX.frame(e) ?? w.frame)
    }

    /// Whether the window that was read is still in front; the menu of an icon belongs to another app, but the work is done in it.
    func inFront(_ r: Reading) -> Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == r.pid || (r.popped && overlay()?.pid == r.pid)
    }
}
