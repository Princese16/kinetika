import AppKit
import ApplicationServices
import KinetikaCore

/// Closing the way a person would: the arrow goes to the red cross and presses it.
extension AXScreen {
    /// `quit`: the app is quit completely, through its icon in the Dock. Otherwise only the window is closed. An empty name: the app in front.
    func closeApp(_ name: String, quit: Bool) async -> ActionResult {
        guard AXIsProcessTrusted() else { return .failed(ScreenError.noPermission.localizedDescription) }
        let app: NSRunningApplication?
        var file: URL?
        if name.isEmpty { app = NSWorkspace.shared.frontmostApplication } else {
            guard let real = catalog.find(name) else { return .failed(L("I didn't find the app “\(name)”.")) }
            file = real.url
            app = catalog.running(real.url)
        }
        guard let app, !app.isTerminated, app.processIdentifier != getpid() else { return .failed(L("\(name) is not running now.")) }
        let pid = app.processIdentifier, title = app.localizedName ?? name
        let text = Action.closeApp(name, quit: quit).brief(on: nil)
        if quit, app.bundleIdentifier != "com.apple.finder" { return await quitFully(app, file: file, title: title, text: text) }

        guard var w = Self.window(pid) else { return quit ? .done : .failed(L("\(title) has no open window.")) }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != pid {
            await point(Cue(text: text, at: (file ?? app.bundleURL).flatMap(dockIcon), taps: true))
            if Task.isCancelled { return .stale("Stopped.") }
            if case let r = await catalog.open(name), r != .done { return r }
            w = await wait(1.2) { Self.window(pid) } ?? w
        }
        let pressed = await pressClose(w, pid: pid, bundle: app.bundleIdentifier ?? "", text: text)
        if Task.isCancelled { return .stale("Stopped.") }
        if !pressed { return .failed(L("I didn't find the close button.")) }
        let gone = await wait(1.5) { app.isTerminated || Self.window(pid).map { !CFEqual($0, w) } ?? true ? true : nil }
        if Task.isCancelled { return .stale("Stopped.") }
        return gone != nil ? .done : .failed(L("I pressed the close button, but the window is still there. Maybe the app is asking something?"))
    }

    /// Like a person: a right click on the icon in the Dock and Quit. If the icon is not visible, the app is asked directly, which is the same Quit.
    private func quitFully(_ app: NSRunningApplication, file: URL?, title: String, text: String) async -> ActionResult {
        var asked = false
        // The ordinary window of some apps is called a dialog too, so only a new one counts as a question.
        let before = Self.questions(app.processIdentifier)
        if let url = [file, app.bundleURL].compactMap({ $0 }).first(where: { dockIcon($0) != nil }), let p = dockIcon(url) {
            await point(Cue(text: text, at: p, taps: true))
            if Task.isCancelled { return .stale("Stopped.") }
            if let i = Bar.at(p), press(i, right: true) == .done {
                let item: AXUIElement? = await wait(1.2) {
                    let items = AX.elements(i.element, kAXChildrenAttribute).filter { AX.string($0, kAXRoleAttribute) == kAXMenuRole }.flatMap { AX.elements($0, kAXChildrenAttribute) }
                    return items.last { Self.saysQuit(AX.string($0, kAXTitleAttribute) ?? "") }
                }
                if let item, !Task.isCancelled {
                    await point(Cue(text: text, at: AX.frame(item).map { CGPoint(x: $0.midX, y: $0.midY) }, taps: true))
                    AXUIElementSetMessagingTimeout(item, 0.6)
                    if !Task.isCancelled { asked = [.success, .cannotComplete].contains(AXUIElementPerformAction(item, kAXPressAction as CFString)) }
                }
                if !asked { for m in AX.elements(i.element, kAXChildrenAttribute) { AXUIElementPerformAction(m, kAXCancelAction as CFString) } }
                popped = nil
            }
        } else { await point(Cue(text: text)) }
        if Task.isCancelled { return .stale("Stopped.") }
        if asked, await wait(4, { app.isTerminated || Self.questions(app.processIdentifier) > before ? true : nil }) == nil, !Task.isCancelled { asked = false }
        // The app still offers to save unsaved work, so it is never forced to quit.
        if !asked, !app.isTerminated { app.terminate() }
        let t = Date()
        let done: Bool? = await wait(20) { app.isTerminated ? true : Date().timeIntervalSince(t) > 5 && Self.questions(app.processIdentifier) > before ? false : nil }
        if Task.isCancelled { return .stale("Stopped.") }
        if done == true { return .done }
        return .failed(done == false ? L("\(title) is asking whether to quit.") : L("\(title) has not quit yet."))
    }
    /// For checks: whether the app is recognised as running and whether its icon is visible.
    public func found(_ name: String) -> String { guard let a = catalog.find(name) else { return "not found" }; return "\(catalog.running(a.url)?.bundleURL?.path ?? "not running") | Dock: \(dockIcon(a.url).map { "\($0)" } ?? "none")" }
    static func saysQuit(_ s: String) -> Bool { let w = Text.words(s); return w.count <= 3 && w.contains { ["quit"].contains($0) } && !w.contains("force") }
    /// How many questions the app shows now ("Save the changes?").
    static func questions(_ pid: pid_t) -> Int {
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.3)
        return AX.elements(root, kAXWindowsAttribute).count { w in
            [kAXDialogSubrole, kAXSystemDialogSubrole].contains(AX.string(w, kAXSubroleAttribute) ?? "") || AX.bool(w, kAXModalAttribute) == true || AX.elements(w, kAXChildrenAttribute).contains { AX.string($0, kAXRoleAttribute) == kAXSheetRole }
        }
    }

    /// Closes several tabs from the right edge. Each is closed with its own cross, so it is impossible to close another one, and after each it counts how many are left.
    func closeTabs(_ pick: TabPick, _ r: Reading) async -> ActionResult {
        guard catalog.browsers.contains(r.state.bundleID), let w = Self.window(r.pid) else { return .failed(L("The front app is not a browser, so I closed no tabs.")) }
        let all = Self.tabs(in: w)
        guard all.count > 1 else { return .failed(L("Only one tab is open here.")) }
        let targets: [AXUIElement]
        switch pick {
        case .last(let n), .first(let n):
            guard n <= all.count else { return .failed(L("Only \(all.count) are open, so I closed nothing.")) }
            if case .last = pick { targets = all.suffix(n) } else { targets = Array(all.prefix(n)) }
        case .others:
            guard let i = all.firstIndex(where: Self.isActive) else { return .failed(L("I can't see which tab is open, so I closed nothing.")) }
            targets = all.enumerated().filter { $0.offset != i }.map(\.element)
        case .ids(let ids):
            targets = all.filter { t in ids.contains { i in r.refs[i].map { CFEqual($0.element, t) } ?? false } }
            guard targets.count == Set(ids).count else { return .stale("Not all of these numbers are tabs of this window; nothing was closed. Take the numbers from the current list.") }
        }
        var done = 0
        for t in targets.reversed() {
            guard !Task.isCancelled else { return .stale("Stopped.") }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == r.pid else { return .stale(L("Closed \(done) of \(targets.count): another app is in front now.")) }
            let now = Self.tabs(in: w)
            // It disappeared by itself or the user has already closed it.
            if now.count > 1, !now.contains(where: { CFEqual($0, t) }) { done += 1; continue }
            let text = targets.count > 1 ? L("Closing \(done + 1) of \(targets.count)") : L("Closing")
            guard now.count > 1 else {
                // The last tab: the window closes with it.
                guard await pressClose(w, pid: r.pid, bundle: r.state.bundleID, text: text) else { return .failed(L("Closed \(done) of \(targets.count).")) }
                done += 1; break
            }
            AXUIElementPerformAction(t, "AXScrollToVisible" as CFString)
            await point(Cue(text: text, at: cross(of: t, in: w), taps: true, cross: true))
            guard !Task.isCancelled else { return .stale("Stopped.") }
            guard press(closing: t) else { return .failed(L("Closed \(done) of \(targets.count): the next tab has no close button.")) }
            let gone: Bool? = await wait(2) { () -> Bool? in
                let n = Self.tabs(in: w)
                return n.count < now.count && !(n.count > 1 && n.contains { CFEqual($0, t) }) ? true : nil
            }
            guard gone == true else { return Task.isCancelled ? .stale("Stopped.") : .failed(L("Closed \(done) of \(targets.count). The next one did not close: maybe the page asks whether you really want to leave?")) }
            done += 1
        }
        return .done
    }

    /// The place of the cross of a tab.
    private func cross(of tab: AXUIElement, in w: AXUIElement) -> CGPoint? {
        guard let f = AX.frame(tab), f.width > 1 else { return nil }
        if let x = AX.elements(tab, kAXChildrenAttribute).last(where: { AX.string($0, kAXRoleAttribute) == kAXButtonRole }), let b = AX.frame(x), b.width > 1 { return CGPoint(x: b.midX, y: b.midY) }
        guard let wf = AX.frame(w) else { return nil }
        return CGPoint(x: min(max(f.minX + min(16, f.width / 2), wf.minX + 8), wf.maxX - 8), y: f.midY)
    }

    /// Presses the cross of exactly this tab without even opening it.
    private func press(closing t: AXUIElement) -> Bool {
        func ok(_ e: AXUIElement, _ a: String) -> Bool { [.success, .cannotComplete].contains(AXUIElementPerformAction(e, a as CFString)) }
        // Safari shows the cross only when the mouse is over it, but a tab always has the "close tab" command.
        if let a = AX.actions(t).first(where: { a in a.hasPrefix("Name:") && ["_closebuttonclicked", "close tab"].contains { Text.fold(a).contains($0) } }) { return ok(t, a) }
        if let x = AX.elements(t, kAXChildrenAttribute).last(where: { AX.string($0, kAXRoleAttribute) == kAXButtonRole }) { return ok(x, kAXPressAction) }
        return false
    }

    /// First it looks for the real button, and if the app does not tell it, for the red cross in the picture of the window.
    func pressClose(_ w: AXUIElement, pid: pid_t, bundle: String, text: String) async -> Bool {
        func front() -> Bool { !Task.isCancelled && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
        let button = AX.element(w, kAXCloseButtonAttribute) ?? AX.elements(w, kAXChildrenAttribute).first { AX.string($0, kAXSubroleAttribute) == kAXCloseButtonSubrole }
        if let button, let f = AX.frame(button), f.width > 1 {
            let p = CGPoint(x: f.midX, y: f.midY)
            await point(Cue(text: text, at: p, taps: true))
            guard front() else { return false }
            if [.success, .cannotComplete].contains(AXUIElementPerformAction(button, kAXPressAction as CFString)) { return true }
            return await mouse(p, pid: pid) == .done
        }
        guard let f = AX.frame(w), let p = await redDot(f, pid: pid, bundle: bundle) else { return false }
        await point(Cue(text: text, at: p, taps: true))
        guard front(), AX.frame(w) == f else { return false }
        return await mouse(p, pid: pid) == .done
    }

    /// The red circle in the top left corner of a window.
    func redDot(_ window: CGRect, pid: pid_t, bundle: String) async -> CGPoint? {
        guard let (image, frame) = await windowImage(Reading(state: ScreenState(appName: "", bundleID: bundle), refs: [:], pid: pid, window: window)) else { return nil }
        let k = CGFloat(image.width) / frame.width
        guard let corner = image.cropping(to: CGRect(x: 0, y: 0, width: 60 * k, height: 60 * k)) else { return nil }
        return Self.redDot(corner, scale: k).map { CGPoint(x: frame.minX + $0.x, y: frame.minY + $0.y) }
    }

    static func redDot(_ image: CGImage, scale k: CGFloat) -> CGPoint? {
        let r = NSBitmapImageRep(cgImage: image)
        var n = 0, sx = 0, sy = 0, x0 = Int.max, x1 = 0, y0 = Int.max, y1 = 0
        for y in 0..<r.pixelsHigh { for x in 0..<r.pixelsWide {
            guard let c = r.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.redComponent > 0.8, c.greenComponent < 0.5, c.blueComponent < 0.5 else { continue }
            n += 1; sx += x; sy += y; x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
        } }
        // Only a round one of 8 to 18 points: a red icon or stripe is not right.
        guard n > 0 else { return nil }
        let w = CGFloat(x1 - x0 + 1) / k, h = CGFloat(y1 - y0 + 1) / k
        guard (8...18).contains(w), abs(w - h) < 2.5, CGFloat(n) / (k * k) > w * h * 0.45 else { return nil }
        return CGPoint(x: CGFloat(sx) / CGFloat(n) / k, y: CGFloat(sy) / CGFloat(n) / k)
    }
}
