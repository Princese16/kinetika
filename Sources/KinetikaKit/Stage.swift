import AppKit
import ApplicationServices
import KinetikaCore

/// How to do visibly what does not need the mouse.
public struct Showing: Equatable, Sendable {
    /// Types the address of a site visibly; otherwise the page opens at once.
    public var typeAddress = true
    /// Looks visibly for an app that is not in the Dock; otherwise it opens at once.
    public var searchApps = false
    public init(typeAddress: Bool = true, searchApps: Bool = false) { self.typeAddress = typeAddress; self.searchApps = searchApps }
}

/// The pointer presses a visible button and the command is given directly: so it is impossible to hit the wrong place.
extension AXScreen {
    struct Spot { var at: CGPoint; var cross = false }

    // MARK: Apps

    func openApp(_ name: String) async -> ActionResult {
        guard let app = catalog.find(name) else { return await catalog.open(name) }
        let text = Action.openApp(app.name).brief(on: nil)
        if let at = dockIcon(app.url) { await point(Cue(text: text, at: at, taps: true)) }
        else if showing.searchApps { await search(app.name) }
        else { await point(Cue(text: text)) }
        if Task.isCancelled { return .stale("Stopped.") }
        return await catalog.open(app.name)
    }

    /// The icon of the app in the Dock, if it is visible now.
    func dockIcon(_ app: URL) -> CGPoint? {
        guard AXIsProcessTrusted(), let dock = Self.running("com.apple.dock") else { return nil }
        let root = AXUIElementCreateApplication(dock)
        AXUIElementSetMessagingTimeout(root, 0.6)
        // The same app may have two icons in the Dock: the real one is the one with the dot.
        let all = AX.elements(root, kAXChildrenAttribute).flatMap { AX.elements($0, kAXChildrenAttribute) }.filter { AX.string($0, kAXSubroleAttribute) == "AXApplicationDockItem" && (AX.raw($0, kAXURLAttribute) as? URL)?.lastPathComponent == app.lastPathComponent }
        let lit = all.filter { AX.bool($0, "AXIsApplicationRunning") == true }
        do {
            for i in lit.isEmpty ? all : lit {
                guard let f = AX.frame(i), f.width > 1 else { continue }
                let p = CGPoint(x: f.midX, y: f.midY)
                return reaches(p, pid: dock) ? p : nil
            }
        }
        return nil
    }

    /// A visible search: the Apps icon, the name, the app that was found. `openApp` opens it, so another app cannot start.
    private func search(_ name: String) async {
        let apps = URL(fileURLWithPath: "/System/Applications/Apps.app")
        let text = L("Searching for “\(Text.clip(name, 20))”")
        await point(Cue(text: text, at: dockIcon(apps), taps: true))
        if Task.isCancelled { return }
        // Apps only opens the search and ends at once, so an "error" is usual here.
        _ = try? await NSWorkspace.shared.openApplication(at: apps, configuration: NSWorkspace.OpenConfiguration())
        // Right after the start the system sometimes does not show the search yet.
        guard let pid = await wait(1.5, { Self.running("com.apple.Spotlight") }) else { return }
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.6)
        func first(_ ok: (AXUIElement) -> Bool) -> AXUIElement? {
            for w in AX.elements(root, kAXWindowsAttribute) { if let e = Self.find(in: w, ok) { return e } }
            return nil
        }
        guard let field = await wait(2, { first { AX.string($0, kAXRoleAttribute) == kAXTextFieldRole } }) else { return }
        if let f = AX.frame(field) { await point(Cue(text: text, at: CGPoint(x: f.minX + min(40, f.width / 2), y: f.midY), writes: true)) }
        // The text is put straight into the field, so it cannot go into another app.
        for n in 1...max(1, name.count) {
            if Task.isCancelled { return }
            AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, String(name.prefix(n)) as CFString)
            try? await Task.sleep(for: .milliseconds(25))
        }
        let cell = await wait(1.5) { first { e in AX.string(e, kAXRoleAttribute) == kAXCellRole && AX.elements(e, kAXChildrenAttribute).contains { AX.string($0, kAXValueAttribute) == name } } }
        if let cell, let f = AX.frame(cell) { await point(Cue(text: Action.openApp(name).brief(on: nil), at: CGPoint(x: f.midX, y: f.midY), taps: true)) }
    }

    // MARK: Pages

    func openPage(_ url: URL) async -> ActionResult {
        let text = Action.openURL(url.absoluteString).brief(on: nil)
        func direct() async -> ActionResult {
            await point(Cue(text: text))
            if Task.isCancelled { return .stale("Stopped.") }
            return NSWorkspace.shared.open(url) ? .done : .failed(L("I could not open the browser."))
        }
        guard AXIsProcessTrusted(), let name = catalog.browser, let app = catalog.find(name), let id = Bundle(url: app.url)?.bundleIdentifier else { return await direct() }
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier != id {
            let r = await openApp(name)
            if Task.isCancelled { return r }
            guard r == .done else { return await direct() }
        }
        if showing.typeAddress, let pid = await wait(1.5, { Self.running(id) }) {
            let shown = await typeAddress(url, text: text, pid: pid, bundle: id)
            if Task.isCancelled { return .stale("Stopped.") }
            if shown { return .done }
        }
        return await direct()
    }

    /// The address of the page in a window: from the page itself, or from the address bar if the browser does not show it yet.
    static func address(of w: AXUIElement) -> String {
        if let e = find(in: w, { AX.string($0, kAXRoleAttribute) == "AXWebArea" }), let u = AX.url(e), u.hasPrefix("http") { return u }
        guard let v = find(in: w, isAddress).flatMap({ AX.string($0, kAXValueAttribute) }), v.contains("."), !v.contains(" ") else { return "" }
        return v.hasPrefix("http") ? v : "https://" + v
    }

    /// The address bar, the address, Enter: in a new tab, or (`here`) in the same one. false: it failed and nothing was opened.
    func typeAddress(_ url: URL, text: String, pid: pid_t, bundle: String, here: Bool = false) async -> Bool {
        var typed = url.absoluteString
        if typed.hasPrefix("https://") { typed.removeFirst(8) }
        if typed.hasSuffix("/") { typed.removeLast() }
        guard typed.count <= (here ? 300 : 90) else { return false }
        func front() -> Bool { !Task.isCancelled && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
        func field() -> AXUIElement? { Self.window(pid).flatMap { Self.find(in: $0, Self.isAddress) } }
        func value() -> String? { field().map { AX.string($0, kAXValueAttribute) ?? "" } }

        guard let now = await wait(3, value) else { return false }
        if !now.isEmpty, !here {
            let before = Self.window(pid).map { Self.tabs(in: $0).count } ?? 0
            let k = KeyChord("cmd+t")!
            await beforeKeys()
            let at = button(for: k, pid: pid, bundle: bundle)
            await point(Cue(text: Action.press(k).brief(on: nil), at: at?.at, taps: at != nil))
            guard front(), Keyboard.press(k) else { return false }
            // The page the user has open is not replaced: wait until a new tab really appears.
            guard await wait(2.5, { value() == "" || (Self.window(pid).map { Self.tabs(in: $0).count } ?? 0) > max(1, before) ? true : nil }) != nil else { return false }
        }
        guard let f = field(), let r = AX.frame(f) else { return false }
        await beforeKeys()
        await point(Cue(text: L("Typing the address"), at: CGPoint(x: r.minX + min(40, r.width / 2), y: r.midY), taps: true, writes: true))
        guard front(), Keyboard.press(KeyChord("cmd+l")!) else { return false }
        let root = AXUIElementCreateApplication(pid)
        func inField() -> Bool { AX.element(root, kAXFocusedUIElementAttribute).map(Self.isAddress) ?? false }
        guard await wait(1, { inField() ? true : nil }) != nil else { return false }
        for ch in typed {
            guard front(), await Keyboard.type(String(ch)) else { return false }
            try? await Task.sleep(for: .milliseconds(12))
        }
        // The browser itself completes the address with another one visited before. That addition is erased.
        var clean = false
        for _ in 0..<12 {
            try? await Task.sleep(for: .milliseconds(50))
            guard front(), inField() else { return false }
            let v = value() ?? ""
            if v == typed { if clean { break }; clean = true; continue }
            clean = false
            if v.hasPrefix(typed) { _ = Keyboard.press(KeyChord("forwarddelete")!) }
        }
        guard clean, front(), inField(), value() == typed else { return false }
        await point(Cue(text: text))
        return front() && Keyboard.press(KeyChord("return")!)
    }

    // MARK: Keys that have a button

    func button(for k: KeyChord, pid: pid_t, bundle: String) -> Spot? {
        guard let w = Self.window(pid) else { return nil }
        let browser = catalog.browsers.contains(bundle)
        func mid(_ e: AXUIElement?) -> Spot? {
            guard let e, let f = AX.frame(e), f.width > 1, f.height > 1 else { return nil }
            return Spot(at: CGPoint(x: f.midX, y: f.midY))
        }
        func bar(_ ids: Set<String>, _ names: Set<String>) -> Spot? {
            guard browser else { return nil }
            return mid(Self.find(in: w) { e in
                guard AX.string(e, kAXRoleAttribute) == kAXButtonRole else { return false }
                if let id = AX.string(e, "AXIdentifier"), ids.contains(id) { return true }
                return [kAXDescriptionAttribute, kAXTitleAttribute].contains { AX.string(e, $0).map { names.contains(Text.fold($0)) } ?? false }
            })
        }
        func neighbour(_ step: Int) -> Spot? {
            let t = Self.tabs(in: w)
            guard t.count > 1, let i = t.firstIndex(where: Self.isActive) else { return nil }
            return mid(t[(i + step + t.count) % t.count])
        }
        switch k.text {
        case "cmd+w":
            var t = Self.tabs(in: w)
            // In other apps equal tabs are also inside dialogs; the tabs of the window are at the top and take almost the whole width.
            if !browser, let wf = AX.frame(w) {
                let f = t.compactMap(AX.frame)
                if f.contains(where: { $0.minY - wf.minY > 120 }) || f.reduce(0, { $0 + $1.width }) < wf.width * 0.6 { t = [] }
            }
            guard t.count > 1 else { return mid(AX.element(w, kAXCloseButtonAttribute)) }
            guard let tab = t.first(where: Self.isActive), let f = AX.frame(tab) else { return nil }
            if let x = AX.elements(tab, kAXChildrenAttribute).last(where: { AX.string($0, kAXRoleAttribute) == kAXButtonRole }), let s = mid(x) { return Spot(at: s.at, cross: true) }
            // The cross in Safari is at the left edge of the tab and visible only when the mouse is over it.
            return Spot(at: CGPoint(x: f.minX + min(16, f.width / 2), y: f.midY), cross: true)
        case "shift+cmd+w": return mid(AX.element(w, kAXCloseButtonAttribute))
        case "cmd+m": return mid(AX.element(w, kAXMinimizeButtonAttribute))
        case "return": return mid(AX.element(w, kAXDefaultButtonAttribute))
        case "escape": return mid(AX.element(w, kAXCancelButtonAttribute))
        case "cmd+t": return bar(["NewTabButton"], ["new tab"])
        case "cmd+[", "cmd+left": return bar(["BackButton"], ["back", "go back"])
        case "cmd+]", "cmd+right": return bar(["ForwardButton"], ["forward", "go forward"])
        case "cmd+r": return bar(["ReloadButton"], ["reload", "reload this page"])
        case "cmd+l": return browser ? mid(Self.find(in: w, Self.isAddress)) : nil
        case "cmd+f": return browser ? nil : mid(Self.find(in: w) { AX.string($0, kAXSubroleAttribute) == kAXSearchFieldSubrole })
        case "ctrl+tab": return neighbour(1)
        case "ctrl+shift+tab": return neighbour(-1)
        default: return nil
        }
    }

    // MARK: Helpers

    static func running(_ id: String) -> pid_t? { NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.processIdentifier }

    static func window(_ pid: pid_t) -> AXUIElement? {
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.6)
        return AX.element(root, kAXFocusedWindowAttribute) ?? AX.element(root, kAXMainWindowAttribute) ?? AX.elements(root, kAXWindowsAttribute).first
    }

    static func isAddress(_ e: AXUIElement) -> Bool {
        guard let r = AX.string(e, kAXRoleAttribute), [kAXTextFieldRole, kAXComboBoxRole].contains(r) else { return false }
        if AX.string(e, "AXIdentifier") == "WEB_BROWSER_ADDRESS_AND_SEARCH_FIELD" { return true }
        return [kAXDescriptionAttribute, kAXTitleAttribute].contains { AX.string(e, $0).map { ["address and search bar"].contains(Text.fold($0)) } ?? false }
    }

    static func isActive(_ tab: AXUIElement) -> Bool {
        if let id = AX.string(tab, "AXIdentifier"), id.contains("isActive=") { return id.contains("isActive=true") }
        return (AX.raw(tab, kAXValueAttribute) as? NSNumber)?.boolValue ?? AX.bool(tab, kAXSelectedAttribute) ?? false
    }

    static func tabs(in w: AXUIElement) -> [AXUIElement] {
        var out: [AXUIElement] = []
        _ = find(in: w) { e in
            if AX.string(e, kAXRoleAttribute) == kAXRadioButtonRole, AX.string(e, kAXSubroleAttribute) == "AXTabButton" { out.append(e) }
            return false
        }
        return out
    }

    /// Looks only in the frame of the window: it does not touch the content of pages and lists, so it is fast.
    static func find(in top: AXUIElement, _ ok: (AXUIElement) -> Bool) -> AXUIElement? {
        var queue = [(top, 0)], i = 0
        let end = Date().addingTimeInterval(0.6)
        while i < queue.count, i < 500, Date() < end {
            let (e, d) = queue[i]; i += 1
            if ok(e) { return e }
            guard d < 14, let r = AX.string(e, kAXRoleAttribute), !["AXWebArea", kAXTableRole, kAXOutlineRole, kAXBrowserRole].contains(r) else { continue }
            queue += AX.elements(e, kAXChildrenAttribute).map { ($0, d + 1) }
        }
        return nil
    }

    func wait<T>(_ seconds: Double, _ get: () -> T?) async -> T? {
        let end = Date().addingTimeInterval(seconds)
        while true {
            if Task.isCancelled { return nil }
            if let v = get() { return v }
            if Date() > end { return nil }
            try? await Task.sleep(for: .milliseconds(60))
        }
    }

    /// For the self-check: what the browser shows now.
    func browserNow() -> (tabs: Int, address: String)? {
        guard let name = catalog.browser, let app = catalog.find(name), let id = Bundle(url: app.url)?.bundleIdentifier, let pid = Self.running(id), let w = Self.window(pid) else { return nil }
        return (max(1, Self.tabs(in: w).count), Self.find(in: w, Self.isAddress).flatMap { AX.string($0, kAXValueAttribute) } ?? "")
    }
}
