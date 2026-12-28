import AppKit
import ApplicationServices
import Carbon.HIToolbox
import KinetikaCore

public enum ScreenError: LocalizedError {
    case noPermission, noApp
    public var errorDescription: String? {
        switch self {
        case .noPermission: L("I need permission: System Settings → Privacy & Security → Accessibility → turn on Kinetika.")
        case .noApp: L("I can't find an open app.")
        }
    }
}

/// What to show next to Kinetika's pointer before an action.
public struct Cue: Equatable, Sendable {
    public var text: String
    /// The place on the screen, y from the top. nil: the pointer stays where it was.
    public var at: CGPoint?
    public var taps = false
    /// Something is being closed: a cross is shown at the place of the click.
    public var cross = false
    /// Something will be typed in that place: the pointer turns into a dot and goes along with the text.
    public var writes = false
    /// The pointer draws a line: it is put exactly here, without flying.
    public var pulls = false
    /// There is a lot to do: it flies faster.
    public var hurry = false
    public init(text: String, at: CGPoint? = nil, taps: Bool = false, cross: Bool = false, writes: Bool = false) { self.text = text; self.at = at; self.taps = taps; self.cross = cross; self.writes = writes }
}

/// Reads the window of the active app through Accessibility and carries out actions.
public actor AXScreen: Screen {
    struct Ref { var element: AXUIElement; var kind: ElementKind; var name: String; var frame: CGRect }
    struct Reading { var state: ScreenState; var refs: [Int: Ref]; var pid: pid_t; var window: CGRect; var web: AXUIElement?; var popped = false }

    /// This number marks our own keys and clicks so that they are not taken for the user's.
    public static let eventMark: Int64 = 0x4B494E4554

    var current: Reading?
    /// The icon in the menu bar or the Dock that was pressed and whose menu may be open now.
    var popped: Popped?
    /// The last whole list that was looked through, and whether the model has already got it.
    var gathered: Gathered? { didSet { given = false } }
    var given = false
    /// How far the content moved with the last scroll.
    var travelled: Scrolled?
    public func scrolled() async -> Scrolled? { defer { travelled = nil }; return travelled }
    /// The search ran out of time.
    var late = false
    /// The last picture made by Kinetika: it can be put into a letter.
    var photo: (png: Data, when: Date)?
    /// The last table written during this job.
    var written = ""
    /// The sheet that was read; `stale`: something has been changed since then.
    var known: SheetRead?, stale = true, readAt = Date.distantPast
    /// A new empty file that was just opened.
    var newBook = false
    /// The last range selected by Kinetika itself, the results of formulas for the model and the place that was already warned about.
    var picked: Area?, note: String?, warned = ""
    /// The board as it was last read, and what was put there one by one.
    var boardSeen: BoardRead?, boardWork = BoardPast.Work(), boardLaid: Set<String> = [], boardRaw = ""
    /// How to draw now: faster in a big diagram; with the laser if the browser does not notice the mouse; the lock of the tools and the colours of the pen.
    var boardQuick = false, boardLaser = false, boardLocked = false, boardInk: String?, boardStyle: Tint?, boardPen: (String, String)?
    /// Which part of the screen the last picture showed.
    var shot: CGRect?
    /// The last window of an app that does not show its buttons: the picture, the place and the text read from it.
    var blind: (image: CGImage, frame: CGRect, lines: [(String, CGRect)])?
    /// How many times the same text has already been marked in this task.
    var marked: [String: Int] = [:]
    /// The place on the screen of text read from the picture, by the number of the element.
    var seen: [Int: CGRect] = [:]
    /// For the self-check: where to put pictures instead of the desktop.
    var folder: URL?
    func save(to f: URL) { folder = f }
    let catalog: AppCatalog
    /// The apps in which pages are read. A check gives only its own window here.
    let browserIDs: Set<String>, testing: Bool
    /// The pages and tabs that Kinetika itself opened for the present job.
    var mine: Set<String> = [], mineTabs: [AXUIElement] = []
    /// The rows of an open YouTube transcript: pressing one turns the video there. `loose`: their times are only about right.
    var spots: (url: String, all: [(Double, AXUIElement)], close: AXUIElement?, loose: Bool)?
    let showing: Showing
    private var woken: Set<pid_t> = []

    static let maxElements = 320
    static let maxVisited = 5000

    /// Before any keys Kinetika's panel must give up the keyboard, otherwise the text would go into it.
    let beforeKeys: @Sendable () async -> Void

    /// The pointer flies to the place; the action comes only after it has arrived.
    let point: @Sendable (Cue) async -> Void

    let draw: @Sendable (Drawing) async -> Void
    let wipe: @Sendable () async -> Void
    /// Shows what was photographed.
    let snap: @Sendable (Snap) async -> Void
    /// Moves Kinetika's bubble away if it covers a place that has to be pressed.
    /// Where on the screen an element of the last reading is.
    public func frame(of id: Int) -> CGRect? { seen[id] ?? current?.refs[id].flatMap { AX.frame($0.element) } }
    let stepAside: @Sendable (CGPoint) async -> Void
    /// Moves Kinetika's pointer itself away.
    let aside: @Sendable (Aside) async -> Void

    public init(catalog: AppCatalog, showing: Showing = Showing(), beforeKeys: @escaping @Sendable () async -> Void = {}, point: @escaping @Sendable (Cue) async -> Void = { _ in },
                draw: @escaping @Sendable (Drawing) async -> Void = { _ in }, wipe: @escaping @Sendable () async -> Void = {}, snap: @escaping @Sendable (Snap) async -> Void = { _ in },
                stepAside: @escaping @Sendable (CGPoint) async -> Void = { _ in }, aside: @escaping @Sendable (Aside) async -> Void = { _ in }, browsers: Set<String>? = nil) {
        self.aside = aside; browserIDs = browsers ?? catalog.browsers; testing = browsers != nil
        self.draw = draw; self.wipe = wipe; self.snap = snap; self.stepAside = stepAside
        self.catalog = catalog; self.showing = showing; self.beforeKeys = beforeKeys; self.point = point
    }

    // MARK: Changes

    private let watch = ScreenWatch()
    private let news = AppNews.shared
    public func mark() async { news.mark(); await watch.mark() }
    public func change() async -> Change? { await watch.change() }
    public func rest() async { news.rest(); await watch.rest() }
    public func peek() async -> ScreenState? {
        guard let s = try? read().state, !Risk.isForbidden(bundleID: s.bundleID), s.elements.count >= 4 else { return nil }
        return s
    }

    // MARK: Reading

    public func closeOwn() async -> Bool { await Front.close() }

    public func snapshot() async throws -> ScreenState {
        var r = try read()
        // Browsers build the tree only when asked, so wait the first time.
        if r.state.elements.count < 4, Self.isWebApp(r.state.bundleID) {
            for _ in 0..<8 {
                try await Task.sleep(for: .milliseconds(200))
                r = try read()
                if r.state.elements.count >= 8 { break }
            }
        }
        blind = nil
        if Self.canSee, Self.isBlind(r) { r = await look(r) }
        edges(&r)
        current = r
        return r.state
    }

    func read() throws -> Reading {
        guard AXIsProcessTrusted() else { throw ScreenError.noPermission }
        // Kinetika's own settings are in front: the window below them is read, and the settings stay where they are.
        guard let front = Front.working() else { throw ScreenError.noApp }
        let top = popped == nil ? nil : overlay()
        if top == nil, let p = popped, Date().timeIntervalSince(p.at) > 4 { popped = nil }
        let over = top.flatMap { $0.pid == front.processIdentifier && $0.menu == nil ? nil : $0 }
        let app = over.flatMap { NSRunningApplication(processIdentifier: $0.pid) } ?? front
        let pid = app.processIdentifier
        let bundle = app.bundleIdentifier ?? ""
        var state = ScreenState(appName: app.localizedName ?? bundle, bundleID: bundle)
        // The content of forbidden apps is not even read.
        if Risk.isForbidden(bundleID: bundle) { return Reading(state: state, refs: [:], pid: pid, window: .zero) }

        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.6)
        if !woken.contains(pid) {
            woken.insert(pid)
            AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            if Self.isChromium(bundle) { AXUIElementSetAttributeValue(root, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
        }
        if let over {
            // Only what has opened is shown: the window below it cannot be pressed now.
            state.windowTitle = L("menu of an icon")
            var walk = Walk(window: over.frame, focused: AX.element(root, kAXFocusedUIElementAttribute))
            if let m = over.menu { walk.menu(m) } else if let w = over.window { walk.visit(w, depth: 0, dialog: false, quiet: false); walk.pages(); walk.split() }
            state.elements = walk.elements
            state.truncated = walk.truncated
            return Reading(state: state, refs: walk.refs, pid: pid, window: over.frame, web: nil, popped: true)
        }
        guard let window = AX.element(root, kAXFocusedWindowAttribute) ?? AX.element(root, kAXMainWindowAttribute)
            ?? AX.elements(root, kAXWindowsAttribute).first else {
            return Reading(state: state, refs: [:], pid: pid, window: .zero)
        }
        AXUIElementSetMessagingTimeout(window, 0.6)
        state.windowTitle = AX.string(window, kAXTitleAttribute) ?? ""
        let frame = AX.frame(window) ?? .infinite
        var walk = Walk(window: frame, focused: AX.element(root, kAXFocusedUIElementAttribute))
        walk.files = bundle == "com.apple.finder"
        // An open pop-up menu is a separate window, but the choice has to be made in it.
        if let m = Self.openMenu(pid) { walk.menu(m) }
        let subrole = AX.string(window, kAXSubroleAttribute) ?? ""
        let modal = AX.bool(window, kAXModalAttribute) ?? false
        walk.visit(window, depth: 0, dialog: modal || subrole == kAXDialogSubrole || subrole == kAXSystemDialogSubrole, quiet: false)
        walk.pages()
        walk.split()
        state.elements = walk.elements
        if let f = walk.focused, AX.string(f, kAXSubroleAttribute) != kAXSecureTextFieldSubrole {
            state.selection = String((AX.string(f, kAXSelectedTextAttribute) ?? "").prefix(6000))
        }
        state.url = walk.url
        state.truncated = walk.truncated
        return Reading(state: state, refs: walk.refs, pid: pid, window: frame, web: walk.web)
    }

    /// The pop-up menu of the app that is open now.
    static func openMenu(_ pid: pid_t) -> AXUIElement? {
        for b in CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [] {
            guard b[kCGWindowOwnerPID as String] as? pid_t == pid, b[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.popUpMenuWindow)),
                  let d = b[kCGWindowBounds as String] as? NSDictionary, let f = CGRect(dictionaryRepresentation: d), f.width > 20, f.height > 20 else { continue }
            var hit: AXUIElement?
            guard AXUIElementCopyElementAtPosition(AXUIElementCreateApplication(pid), Float(f.midX), Float(f.midY), &hit) == .success, var e = hit else { continue }
            for _ in 0..<6 {
                if AX.string(e, kAXRoleAttribute) == kAXMenuRole { return e }
                guard let up = AX.element(e, kAXParentAttribute) else { break }
                e = up
            }
        }
        return nil
    }

    static let chromium = ["com.google.chrome", "com.brave.browser", "com.microsoft.edgemac", "company.thebrowser", "com.vivaldi.vivaldi", "com.operasoftware.opera", "org.chromium.chromium", "com.openai.atlas", "ai.perplexity.comet"]
    static func isChromium(_ b: String) -> Bool { chromium.contains { b.lowercased().hasPrefix($0) } }
    static func isWebApp(_ b: String) -> Bool {
        isChromium(b) || ["com.apple.safari", "org.mozilla.firefox", "com.tinyspeck.slackmacgap", "com.hnc.discord", "com.microsoft.teams2", "notion.id"].contains { b.lowercased().hasPrefix($0) }
    }

    // MARK: Actions

    public func perform(_ action: Action, on state: ScreenState) async -> ActionResult {
        if Front.isOwn, action.needsFront, !(await Front.giveBack(to: current?.pid)) { return Task.isCancelled ? .stale("Stopped.") : .failed(L("My settings are in front. Close them and say it again.")) }
        let r = await act(action, on: state)
        if r == .done { touched(action, on: state) }
        return r
    }

    private func act(_ action: Action, on state: ScreenState) async -> ActionResult {
        switch action {
        case .cells(let at, let t, let look): return await put(Cells.grid(t), at: at, replaces: true, look: look)
        case .range(let at, let clear, let fit): return await select(at, clear: clear, fit: fit)
        case .board(let t): return await drawBoard(t)
        case .fill(let t?) where Risk.isOffice(state) && state.elements.contains(where: Self.isNameBox): return await put(Cells.grid(t), at: nil, replaces: false)
        case .openApp(let name): return await openApp(name)
        case .bar(let name): return await pressBar(name)
        case .closeApp(let name, let quit): return await closeApp(name, quit: quit)
        case .openURL(let u):
            guard let url = URL(string: u) else { return .failed(L("The address is not valid.")) }
            return await openPage(url)
        case .wait(let s):
            await point(Cue(text: action.brief(on: state)))
            try? await Task.sleep(for: .seconds(s))
            return .done
        case .clearMarks: await wipe(); return .done
        case .addSketch: return .failed("nothing is drawn yet")
        case .sketch(let s, let at): await point(Cue(text: action.brief(on: state))); await draw(sketch(s, at: at)); return .done
        case .aside(let to):
            if case .element(let id) = to {
                guard let r = current, let f = seen[id] ?? r.refs[id].flatMap({ AX.frame($0.element) }) else { return .stale(L("The element is gone.")) }
                await point(Cue(text: "", at: CGPoint(x: f.midX, y: f.maxY - min(4, f.height / 4))))
            } else if to == .mouse {
                guard let p = CGEvent(source: nil)?.location else { return .failed("The place of the mouse is not known.") }
                // Beside it, so that the user's own mouse pointer is not covered.
                await point(Cue(text: L("Here"), at: CGPoint(x: p.x + 14, y: p.y + 18)))
            } else { await aside(to) }
            return .done
        case .screenshot(let s):
            if s != .screen, let r = current, Front.working()?.processIdentifier != r.pid { return .stale(L("Another app is in front now.")) }
            await point(Cue(text: action.brief(on: state)))
            return await saveScreenshot(s)
        default: break
        }
        travelled = nil
        guard AXIsProcessTrusted() else { return .failed(ScreenError.noPermission.localizedDescription) }
        guard let r = current, r.state == state else { return .stale(L("The screen has changed.")) }
        guard inFront(r) else {
            return .stale(L("Another app is in front now."))
        }
        if case .mark(let m) = action, m.shape == .outline {
            let (d, why) = await outline(m)
            guard let d, let f = d.rects.first else { return .failed(why) }
            let from = d.edge.first?.first.map { CGPoint(x: f.minX + $0.x * f.width, y: f.minY + $0.y * f.height) } ?? CGPoint(x: f.midX, y: f.minY)
            await point(Cue(text: action.brief(on: state), at: from))
            if Task.isCancelled { return .stale("Stopped.") }
            await draw(d)
            return .done
        }
        if case .mark(let m) = action {
            guard let d = await locate(m), let f = d.rects.first else { return .failed("This text or element was not found on the visible screen, so nothing was drawn. It may be hidden behind another part of the window or further up or down: bring it into view with find and its exact words, then draw again. Give words as text or id; a place from the picture (at) is only for pictures and areas, not for words.") }
            // The pointer does not visit many drawings one by one: that would take too long.
            if marked.values.reduce(0, +) <= 8 { await point(Cue(text: action.brief(on: state), at: m.shape == .underline ? CGPoint(x: f.minX, y: f.maxY + 2) : CGPoint(x: f.midX, y: f.maxY + 6))) }
            if Task.isCancelled { return .stale("Stopped.") }
            await draw(d)
            return .done
        }
        if case .closeTabs(let pick) = action { return await closeTabs(pick, r) }
        // The window of an app that was just opened may appear a little later.
        if case .press(let k) = action, k.closes, await wait(1.2, { Self.window(r.pid) }) == nil { return Task.isCancelled ? .stale("Stopped.") : .failed(L("I found no window to close.")) }
        // The cross of the window is really pressed, not done with keys: some apps do not understand ⌘W. The cross of a tab stays as it was.
        if case .press(let k) = action, k.closes, button(for: k, pid: r.pid, bundle: r.state.bundleID)?.cross != true, let w = Self.window(r.pid) {
            if await pressClose(w, pid: r.pid, bundle: r.state.bundleID, text: action.brief(on: state)) { return .done }
            if Task.isCancelled { return .stale("Stopped.") }
        }
        await point(cue(action, r))
        // While the pointer was flying, the user may have stopped it or switched to another app.
        if Task.isCancelled { return .stale("Stopped.") }
        guard inFront(r) else { return .stale(L("Another app is in front now.")) }
        switch action {
        case .click(let id):
            if let f = seen[id], r.state.opaque { return await tap(f, r) }
            guard let ref = r.refs[id] else { return .stale(L("The element is gone.")) }
            return await click(ref, pid: r.pid)
        case .tap(let box, _): return await tap(box, r)
        case .mouse(let p, let s): return await mouse(p, s, r)
        case .drag(let a, let b): return await drag(a, b, r)
        case .slide(let id, let p): return await slide(id, p, r)
        case .select(let id, let t, let l): return await select(id, Passage(t), l, r)
        case .attach(let id): return await attach(id, r)
        case .type(let id, let text): return await type(text, into: id.flatMap { r.refs[$0] }, missing: id != nil && r.refs[id!] == nil, pid: r.pid)
        case .replace(let id, let text):
            guard let ref = r.refs[id] else { return .stale(L("The field is gone.")) }
            return await type(text, into: ref, missing: false, pid: r.pid, replacing: true)
        case .fill(let t):
            await beforeKeys()
            // Spreadsheet apps often do not show a cell as a text field, so only passwords are checked here.
            let focus = AX.element(AXUIElementCreateApplication(r.pid), kAXFocusedUIElementAttribute)
            guard !IsSecureEventInputEnabled(), focus.flatMap({ Node($0) })?.secure != true else { return .failed(L("I don't touch password fields.")) }
            guard let t else { return .failed(L("Pasting failed.")) }
            return t.contains("\t") ? await fillTable(t, pid: r.pid) : await paste(t) ? .done : .failed(L("Pasting failed."))
        case .press(let k):
            await beforeKeys()
            return Keyboard.press(k) ? .done : .failed(L("I don't know this key."))
        case .find(let t, let near): return await find(t, r, near: near)
        case .scroll(.all, _, let near): return await through(area(near, r), r, seconds: 40)
        case .scroll(let d, let pages, let near):
            let a = area(near, r)
            // Scroll step by step so that nothing is left unseen.
            guard d == .up || d == .down, a.isReal, a.height > 10, var here = visible(a, pid: r.pid), here.rows.count >= 3 else { return scroll(d, pages: pages, window: a) }
            return await travel(d == .down ? pages : -pages, a, r, from: &here)
        case .fit(let ids, let texts): return await fit(ids, texts, r)
        default: return .done
        }
    }

    /// The frame of the place on the screen.
    func spot(_ s: Aim, _ r: Reading) -> CGRect? {
        switch s {
        case .element(let id): return seen[id] ?? r.refs[id].flatMap { AX.frame($0.element) }.flatMap { $0.width > 1 && $0.height > 1 ? $0 : nil }
        case .place(let b, _): return place(b)
        }
    }

    /// Where the text cursor blinks now (y from the top). nil: the app does not say.
    public nonisolated static func caret() -> CGPoint? {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.15)
        guard let f = AX.element(root, kAXFocusedUIElementAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(f, 0.15)
        var v: AnyObject?, sel = CFRange()
        guard AXUIElementCopyAttributeValue(f, kAXSelectedTextRangeAttribute as CFString, &v) == .success, let v, CFGetTypeID(v) == AXValueGetTypeID(), AXValueGetValue(v as! AXValue, .cfRange, &sel) else { return nil }
        // Many apps do not know the size of an empty place, so take the last letter written.
        guard sel.location > 0, let r = AX.bounds(f, NSRange(location: sel.location - 1, length: 1)), r.height > 4, r.height < 200, let box = AX.frame(f), box.insetBy(dx: -4, dy: -4).contains(CGPoint(x: r.midX, y: r.midY)) else { return nil }
        return CGPoint(x: r.maxX, y: r.midY)
    }

    private func cue(_ a: Action, _ r: Reading) -> Cue {
        var c = Cue(text: a.brief(on: r.state))
        let ref: Ref?
        switch a {
        case .click(let id): ref = r.refs[id]; c.taps = true; if let f = seen[id], r.state.opaque { c.at = CGPoint(x: f.midX, y: f.midY) }
        case .tap(let box, _): ref = nil; c.taps = true; if let f = place(box) { c.at = CGPoint(x: f.midX, y: f.midY) }
        case .mouse(_, let s): ref = nil; c.taps = true; c.at = spot(s, r).map { CGPoint(x: $0.midX, y: $0.midY) }
        case .drag(let s, _): ref = nil; c.at = spot(s, r).map { CGPoint(x: $0.midX, y: $0.midY) }
        case .slide(let id, _): ref = r.refs[id]
        case .select(let id, _, _), .attach(let id): ref = id.flatMap { r.refs[$0] }
        case .type(let id, _): ref = id.flatMap { r.refs[$0] }; c.writes = true
        case .replace(let id, _): ref = r.refs[id]; c.writes = true
        case .scroll(_, _, let near), .find(_, let near):
            ref = nil
            let w = area(near, r)
            if w.isReal, w.height > 10 { c.at = CGPoint(x: w.midX, y: w.midY) }
        case .press(let k):
            ref = nil
            if let s = button(for: k, pid: r.pid, bundle: r.state.bundleID) { c.at = s.at; c.taps = true; c.cross = s.cross }
        default: ref = nil
        }
        guard let ref, let f = AX.frame(ref.element), f.width > 1, f.height > 1 else { return c }
        // In a big field show the start of the text and not the middle.
        var p = ref.kind == .field ? CGPoint(x: f.minX + min(f.width / 2, 40), y: f.minY + min(f.height / 2, 16)) : CGPoint(x: f.midX, y: f.midY)
        if r.window.isReal, r.window.width > 1 {
            p.x = min(max(p.x, r.window.minX), r.window.maxX); p.y = min(max(p.y, r.window.minY), r.window.maxY)
        }
        c.at = p
        return c
    }

    /// Is this app really at that place and not another window above it?
    func reaches(_ p: CGPoint, pid: pid_t) -> Bool {
        var hit: AXUIElement?
        var hitPid: pid_t = 0
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &hit) == .success, let hit else { return false }
        return AXUIElementGetPid(hit, &hitPid) == .success && hitPid == pid
    }

    /// For the self-check: the place of an element and whether the mouse would reach it there.
    func target(_ id: Int) -> (frame: CGRect, free: Bool)? {
        guard let r = current, let ref = r.refs[id], let f = AX.frame(ref.element) else { return nil }
        return (f, reaches(CGPoint(x: f.midX, y: f.midY), pid: r.pid))
    }

    /// Is this still the same button that the model saw and the user confirmed?
    func unchanged(_ ref: Ref) -> Bool {
        guard let n = Node(ref.element) else { return false }
        return n.kind == ref.kind && n.name() == ref.name && n.enabled
    }

    func click(_ ref: Ref, pid: pid_t) async -> ActionResult {
        guard unchanged(ref) else { return .stale(L("The element has changed or disappeared.")) }
        if ref.kind == .field {
            AXUIElementSetAttributeValue(ref.element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            if AX.bool(ref.element, kAXFocusedAttribute) == true { return .done }
            return await mouseClick(ref, pid: pid)
        }
        let actions = AX.actions(ref.element)
        // One click only selects a file icon; a double click opens it.
        for name in [kAXPressAction, kAXPickAction, "AXOpen"] where actions.contains(name) && !(name == "AXOpen" && ref.kind == .image) {
            switch AXUIElementPerformAction(ref.element, name as CFString) {
            // "cannotComplete" is returned also when the click opens a menu or a dialog.
            case .success, .cannotComplete: return .done
            case .invalidUIElement: return .stale(L("The element has disappeared."))
            default: continue
            }
        }
        if ref.kind == .row, AXUIElementSetAttributeValue(ref.element, kAXSelectedAttribute as CFString, kCFBooleanTrue) == .success { return .done }
        return await mouseClick(ref, pid: pid)
    }

    private func mouseClick(_ ref: Ref, pid: pid_t) async -> ActionResult {
        guard let f = AX.frame(ref.element), f.width > 1, f.height > 1 else { return .failed(L("I can't find where to press.")) }
        return await mouse(CGPoint(x: f.midX, y: f.midY), pid: pid)
    }

    func mouse(_ p: CGPoint, pid: pid_t) async -> ActionResult {
        await stepAside(p)
        if let i = Bar.at(p) { return press(i) }
        guard reaches(p, pid: pid) else { return .failed(L("Another window covers that place.")) }
        guard Hand.shared.click(p, pid: pid, signature: current?.state.signature ?? "") else { return .failed(L("The press failed.")) }
        return .done
    }

    /// The selected place in the field: start and length. nil: the app does not say.
    static func range(_ e: AXUIElement) -> CFRange? {
        var v: CFTypeRef?, r = CFRange()
        guard AXUIElementCopyAttributeValue(e, kAXSelectedTextRangeAttribute as CFString, &v) == .success, let v, CFGetTypeID(v) == AXValueGetTypeID(), AXValueGetValue(v as! AXValue, .cfRange, &r) else { return nil }
        return r
    }

    /// The text of the field; some web editors keep it only inside.
    static func written(_ e: AXUIElement) -> String? {
        if let v = AX.string(e, kAXValueAttribute), !v.isEmpty { return v }
        guard let n = Node(e), !n.secure else { return nil }
        return n.fullText
    }

    /// Goes to the end of the text. false: the app says that the cursor is somewhere else.
    private func toEnd(_ e: AXUIElement, node: Node, of text: String) async -> Bool {
        guard let k = KeyChord(node.role == kAXTextFieldRole ? "cmd+right" : "cmd+down"), Keyboard.press(k) else { return false }
        try? await Task.sleep(for: .milliseconds(50))
        guard let r = Self.range(e) else { return true }
        return r.length == 0 && r.location >= text.utf16.count
    }

    /// Selects one place in the text and makes sure that exactly it is selected. `wide`: the word before it is selected too.
    func select(_ h: Hunk, in e: AXUIElement, node: Node) async -> (ok: Bool, wide: Bool) {
        // Editors like the one in Discord do not learn about a new place at once.
        let web = Self.inWeb(e)
        var want = CFRange(location: h.at, length: h.old.utf16.count)
        if AX.isSettable(e, kAXSelectedTextRangeAttribute), let v = AXValueCreate(.cfRange, &want), AXUIElementSetAttributeValue(e, kAXSelectedTextRangeAttribute as CFString, v) == .success {
            for _ in 0..<5 {
                try? await Task.sleep(for: .milliseconds(30))
                if let r = Self.range(e), r.location == want.location, r.length == want.length, h.old.isEmpty || AX.string(e, kAXSelectedTextAttribute).map({ $0 == h.old }) ?? true {
                    if web { try? await Task.sleep(for: .milliseconds(130)) }
                    return (true, false)
                }
            }
        }
        // The app does not allow setting the place: go there with the arrow keys, like a person.
        let old = h.lead + h.old
        guard !old.isEmpty, h.after <= 600, old.count <= 200, Keyboard.press(KeyChord(node.role == kAXTextFieldRole ? "cmd+right" : "cmd+down")!) else { return (false, false) }
        guard await Keyboard.walk(left: h.after, marking: old.count) else { return (false, false) }
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(40))
            if AX.string(e, kAXSelectedTextAttribute) == old { if web { try? await Task.sleep(for: .milliseconds(130)) }; return (true, true) }
        }
        return (false, false)
    }

    /// Corrects only the places that differ, from the end to the start. nil: it failed, the whole text has to be written.
    private func mend(_ hunks: [Hunk], in e: AXUIElement, node: Node, was: String, line: Keyboard.Line, ok: @escaping () -> Bool) async -> Bool? {
        for h in hunks.reversed() {
            guard ok(), !Task.isCancelled else { return false }
            var new = h.new
            if h.old.isEmpty, h.after == 0 { guard await toEnd(e, node: node, of: was) else { return nil } } else {
                let s = await select(h, in: e, node: node)
                guard ok(), !Task.isCancelled else { return false }
                guard s.ok else { return nil }
                if s.wide { new = h.lead + new }
            }
            if new.isEmpty { guard Keyboard.press(KeyChord("delete")!) else { return nil } } else { guard await Keyboard.flow(new, line: line, ok: ok) else { return false } }
            if hunks.count > 1 { try? await Task.sleep(for: .milliseconds(60)) }
        }
        if hunks.last.map({ $0.after > 0 }) == true, ok() { _ = Keyboard.press(KeyChord(node.role == kAXTextFieldRole ? "cmd+right" : "cmd+down")!) }
        return true
    }

    private func type(_ text: String, into ref: Ref?, missing: Bool, pid: pid_t, replacing: Bool = false) async -> ActionResult {
        if missing { return .stale(L("The field is gone.")) }
        await beforeKeys()
        let root = AXUIElementCreateApplication(pid)
        if let ref {
            guard unchanged(ref) else { return .stale(L("The field has changed or disappeared.")) }
            guard ref.kind == .field else { return .failed(L("I can't type here: it is not a field.")) }
            if case let r = await click(ref, pid: pid), r != .done { return r }
            try? await Task.sleep(for: .milliseconds(60))
        }
        guard let focus = AX.element(root, kAXFocusedUIElementAttribute) else { return .failed(L("No field is selected.")) }
        guard let node = Node(focus), !node.secure, !IsSecureEventInputEnabled() else { return .failed(L("I don't touch password fields.")) }
        // In a table, letters in the wrong field would overwrite a cell.
        if let ref, let s = current?.state, Risk.isOffice(s), !Self.related(ref.element, focus) { return .failed("The cursor did not get into that field, so nothing was typed.") }
        guard node.kind == .field || AX.isSettable(focus, kAXSelectedTextRangeAttribute) || AX.string(focus, kAXRoleAttribute) == "AXWebArea" else {
            return .failed(L("No text field is selected."))
        }
        let before = Self.written(focus)
        let ok: () -> Bool = { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid && !IsSecureEventInputEnabled() }
        let line: Keyboard.Line = node.role == kAXTextFieldRole ? .space : Self.inWeb(focus) ? .shift : .paste
        let careful = Risk.isCareful(bundleID: current?.state.bundleID ?? "")
        // After typing the whole field is checked (and restored if needed), not only the changed part.
        var whole = text, text = text, mended = false
        // An empty line added at the end by the editor is not part of the text.
        let base = before.map { b in b.hasSuffix("\n") && !whole.hasSuffix("\n") && (Self.range(focus)?.location ?? 0) < b.utf16.count ? String(b.dropLast()) : b } ?? ""
        // A person does not rewrite the whole text because of one word: change only what differs.
        if replacing, !careful, !text.contains("\t"), let hunks = Hunk.between(base, text) {
            switch await mend(hunks, in: focus, node: node, was: base, line: line, ok: ok) {
            case true?: mended = true
            case false?: return Task.isCancelled ? .stale("Stopped.") : .failed(L("I stopped typing: another window came to the front."))
            case nil: break
            }
        }
        if replacing, !mended, let r = await selectAll(focus, node: node) { return r }
        // Added to what the field already has: at the end, not where the cursor happens to be.
        if !replacing, ref != nil, !careful, node.role == kAXTextAreaRole, !Self.plain(base).isEmpty, !(current.map { Risk.isOffice($0.state) } ?? false), await toEnd(focus, node: node, of: base) {
            if let l = base.last, let f = text.first, !l.isWhitespace, f.isLetter || f.isNumber { text = " " + text; whole = text }
        }
        if !mended {
            // Typed letter by letter like a person, only very fast. It is pasted only where typing would spoil the text:
            // in a command line, with tabs and in lists that apps fill by themselves.
            let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            let list = lines.count > 1 && lines.contains { l in ["- ", "* ", "• "].contains { l.hasPrefix($0) } || l.prefix(4).contains(". ") && l.first!.isNumber }
            if text.contains("\t") || list || (lines.count > 1 && careful) {
                guard await paste(text) else { return .failed(L("Pasting failed.")) }
            } else {
                guard await Keyboard.flow(text, line: line, ok: ok) else { return Task.isCancelled ? .stale("Stopped.") : .failed(L("I stopped typing: another window came to the front.")) }
            }
        }
        // Check that the text really appeared and was not only "sent".
        guard before != nil || Self.written(focus) != nil else { return .done }
        let want = Self.plain(whole)
        func right() async -> Bool {
            var last = "", idle = 0
            // A slow app goes on writing for a while, so wait until the text stops growing.
            for _ in 0..<80 where idle < 12 {
                let raw = Self.written(focus) ?? "", now = Self.plain(raw)
                // While correcting, the old text may still be longer: wait for the exact one or until it settles.
                if now.contains(want), mended ? raw == whole || now == want && idle >= 3 : !replacing || now.count <= want.count + 2 {
                    // The letters are in place; wait a moment longer for the last dot or exclamation mark.
                    for _ in 0..<8 where !(Self.written(focus) ?? "").contains(whole.suffix(1)) || !(Self.written(focus) ?? "").contains(whole.suffix(6)) { try? await Task.sleep(for: .milliseconds(25)) }
                    return true
                }
                idle = now == last ? idle + 1 : 0
                last = now
                if Task.isCancelled { return false }
                try? await Task.sleep(for: .milliseconds(100))
            }
            return false
        }
        if await right() { return .done }
        if Task.isCancelled { return .stale("Stopped.") }
        // The app "corrected" the typed text in its own way: if the field is only ours, put in the exact text.
        if replacing || Self.plain(before ?? "").isEmpty, let n = Node(focus), !n.secure, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid, !Self.plain(n.fullText).isEmpty,
           await selectAll(focus, node: n) == nil, await paste(whole), await right() { return .done }
        if replacing { return .failed(L("The text did not change as I expected. ⌘Z undoes it.")) }
        return .failed(L("The text did not appear in the field."))
    }

    /// Pastes a table and checks it: the pasted cells stay selected, so copy and compare them.
    private func fillTable(_ t: String, pid: pid_t) async -> ActionResult {
        let size = Sheet.size(t)
        // First see whether the place is empty: never write over the user's data.
        // Its own table that was just written may be corrected.
        if let there = await cells(size.rows, size.columns, pid: pid), Sheet.hasData(there), !Sheet.isPart(there, of: written) {
            return .failed("These cells already hold data (\(PlannerWire.said(there))), so nothing was written. Choose an empty place: the first empty row below the data, or a new sheet, and fill there.")
        }
        guard !Task.isCancelled, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return .stale(L("Another app is in front now.")) }
        guard await paste(t) else { return .failed(L("Pasting failed.")) }
        for wait in [500, 900, 1500] {
            try? await Task.sleep(for: .milliseconds(wait))
            guard !Task.isCancelled else { return .stale("Stopped.") }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return .stale(L("Another app is in front now.")) }
            if let got = await copied(), Sheet.holds(t, got) { written = t; return .done }
        }
        return .failed("The table is not in the cells: the paste did not reach the grid. Click the first cell of the grid itself (send look=true and give its place with at), and only then fill again. Do not say it is written.")
    }

    /// Selects an area of this size from the current cell and returns what is in it.
    func cells(_ rows: Int, _ columns: Int, pid: pid_t) async -> String? {
        for (key, n) in [("shift+right", columns - 1), ("shift+down", rows - 1)] {
            for _ in 0..<max(0, min(n, 60)) {
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid, Keyboard.press(KeyChord(key)!) else { return nil }
            }
            try? await Task.sleep(for: .milliseconds(120))
        }
        let got = await copied()
        // Removes the copying frame so that the app pastes our text and not its own copy.
        _ = Keyboard.press(KeyChord("escape")!)
        try? await Task.sleep(for: .milliseconds(80))
        return got
    }

    /// For checks: the area from the current cell.
    public func area(_ rows: Int, _ columns: Int) async -> String? { guard let p = current?.pid else { return nil }; return await cells(rows, columns, pid: p) }

    /// What is selected now (through the clipboard); the user's clipboard is restored.
    private func copied() async -> String? {
        let mark = "kinetika-" + UUID().uuidString
        let c = Keyboard.Clipboard(mark)
        defer { c.restore(force: true) }
        guard Keyboard.press(KeyChord("cmd+c")!) else { return nil }
        for _ in 0..<15 {
            try? await Task.sleep(for: .milliseconds(80))
            if let s = NSPasteboard.general.string(forType: .string), s != mark, !s.isEmpty { return s }
        }
        return nil
    }

    private func paste(_ text: String) async -> Bool {
        let c = Keyboard.Clipboard(text)
        defer { c.restore() }
        guard Keyboard.press(KeyChord("cmd+v")!) else { return false }
        try? await Task.sleep(for: .milliseconds(350))
        return true
    }

    /// Is one element inside the other (or are they the same)?
    static func related(_ a: AXUIElement, _ b: AXUIElement) -> Bool {
        func inside(_ e: AXUIElement, _ top: AXUIElement) -> Bool {
            var e = e
            for _ in 0..<12 { if CFEqual(e, top) { return true }; guard let up = AX.element(e, kAXParentAttribute) else { return false }; e = up }
            return false
        }
        return inside(a, b) || inside(b, a)
    }

    /// Is the field on a page (in a browser or in an app that is a page inside)?
    static func inWeb(_ e: AXUIElement) -> Bool {
        var e = e
        for _ in 0..<60 {
            if AX.string(e, kAXRoleAttribute) == "AXWebArea" { return true }
            guard let up = AX.element(e, kAXParentAttribute) else { return false }
            e = up
        }
        return false
    }

    /// Selects the whole text of the field and checks that only it is selected. nil: it worked.
    func selectAll(_ focus: AXUIElement, node: Node) async -> ActionResult? {
        let old = Self.plain(node.fullText)
        if old.isEmpty { return nil }
        guard Keyboard.press(KeyChord("cmd+a")!) else { return .failed(L("Selecting the text failed.")) }
        for _ in 0..<10 {
            try? await Task.sleep(for: .milliseconds(60))
            // Not all apps say what is selected; then only the result is checked.
            guard let s = AX.string(focus, kAXSelectedTextAttribute) else { return nil }
            let got = Self.plain(s)
            if got == old { return nil }
            if got.count > old.count + 2 { return .failed(L("More than this field was selected, so I changed nothing.")) }
        }
        return .failed(L("I could not select the whole text, so I changed nothing."))
    }

    // MARK: The picture

    public static var canSee: Bool { CGPreflightScreenCaptureAccess() }

    static func plain(_ s: String) -> String {
        s.filter { $0.isLetter || $0.isNumber }.lowercased()
    }

    func scroll(_ d: ScrollDirection, pages: Double, window: CGRect, seen: String? = nil) -> ActionResult {
        guard window.isReal, window.height > 10 else { return .failed(L("I can't find the window.")) }
        let big = d == .top || d == .bottom
        let total = big ? 60_000.0 : max(1, window.height * pages)
        let steps = big ? 12 : 8
        let sign: Double = (d == .up || d == .top) ? 1 : -1
        let p = CGPoint(x: window.midX, y: window.midY)
        guard let pid = current?.pid, Hand.shared.scroll(p, by: sign * total, steps: steps, pid: pid, signature: seen ?? current?.state.signature ?? "") else { return .failed(L("Scrolling failed.")) }
        return .done
    }

    // MARK: Waiting

    public func settle(after action: Action) async {
        let least: Double, most: Double
        switch action {
        case .type, .replace, .wait, .mark, .follow, .unfollow, .lines, .seen, .sketch, .addSketch, .clearMarks, .rule, .dropRule, .record, .stopRecord, .screenshot, .remember, .forget, .aside, .mytext, .ask, .long, .readPage, .moment, .camera, .job, .note, .todo: least = 0.08; most = 0.08
        case .fill: least = 0.5; most = 2
        case .cells, .range, .board: least = 0.05; most = 0.05
        case .scroll, .find, .fit: least = 0.12; most = 0.12
        case .openURL: least = 0.9; most = 7
        case .openApp: least = 0.3; most = 4
        case .closeApp: least = 0.2; most = 1.5
        case .select: least = 0.08; most = 0.08
        case .click, .tap, .press, .bar, .closeTabs, .mouse, .drag, .slide, .attach: least = 0.25; most = 2.5
        }
        let start = ContinuousClock.now
        func passed() -> Double { let d = ContinuousClock.now - start; return Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18 }
        // Wakes up when the window changes and settles. If nothing happens in 0.6 s, it does not wait longer.
        switch action {
        case .click, .tap, .press, .closeTabs, .openApp, .mouse, .drag, .slide, .attach:
            var moved = Date()
            let patience = if case .openApp = action { most } else { 0.6 }
            while passed() < most, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(30))
                guard let (change, moving) = await watch.step() else { break }
                if moving { moved = Date() }
                switch Calm.judge(passed: passed(), change: change, still: Date().timeIntervalSince(moved), news: news.news, patience: patience) {
                case .giveUp: return
                case .wait: continue
                case .go: break
                }
                let r = try? read()
                if r?.web.flatMap({ AX.bool($0, "AXLoaded") }) == false, passed() < 2 { continue }
                if r?.state.elements.isEmpty ?? true, Self.isWebApp(r?.state.bundleID ?? "") { continue }
                return
            }
        default: break
        }
        guard passed() < most else { return }
        if passed() < least { try? await Task.sleep(for: .seconds(least - passed())) }
        var last = "", same = passed()
        while passed() < most, !Task.isCancelled {
            let r = try? read(), now = r?.state
            let sig = now?.signature ?? ""
            if sig != last { same = passed() }
            // The page is still loading: only its frame is shown and the text will come soon. A page that loads forever is not waited for.
            let loading = r?.web.flatMap { AX.bool($0, "AXLoaded") } == false && passed() - same < 2
            // After opening an address an empty tab without an address is seen at first: the page is not there yet.
            if action.isOpenURL, Self.isWebApp(now?.bundleID ?? ""), now?.url.hasPrefix("http") != true { last = sig; try? await Task.sleep(for: .milliseconds(120)); continue }
            if sig == last, !loading, !(now?.elements.isEmpty ?? true) { return }
            // The app does not tell its content: waiting until "something appears" makes no sense.
            if passed() > 0.7, sig == last, NSWorkspace.shared.frontmostApplication.flatMap({ Self.window($0.processIdentifier) }) != nil,
               !Self.isWebApp(now?.bundleID ?? "") { return }
            last = sig
            try? await Task.sleep(for: .milliseconds(150))
        }
    }
}

// MARK: - Going through the tree

/// The properties of one element, read in one call.
struct Node {
    let element: AXUIElement
    let role: String, subrole: String
    let title: String, desc: String, value: String, placeholder: String, help: String
    let enabled: Bool
    let frame: CGRect?
    let children: [AXUIElement]

    static let names = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute,
        kAXPlaceholderValueAttribute, kAXHelpAttribute, kAXEnabledAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute,
    ]

    init?(_ e: AXUIElement) {
        var out: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(e, Self.names as CFArray, [], &out) == .success, let v = out as? [AnyObject], v.count == Self.names.count,
              let role = v[0] as? String else { return nil }
        element = e
        self.role = role
        subrole = v[1] as? String ?? ""
        title = v[2] as? String ?? ""
        desc = v[3] as? String ?? ""
        value = subrole == kAXSecureTextFieldSubrole ? "" : AX.text(v[4])
        placeholder = v[5] as? String ?? ""
        help = v[6] as? String ?? ""
        enabled = v[7] as? Bool ?? true
        frame = AX.rect(v[8], v[9])
        children = v[10] as? [AXUIElement] ?? []
    }

    /// The text of the field. Web editors (Gmail, for example) sometimes keep it only inside.
    var fullText: String {
        if !value.isEmpty || secure { return value }
        var parts: [String] = [], left = 600
        func walk(_ kids: [AXUIElement], _ depth: Int) {
            guard depth < 30 else { return }
            for k in kids {
                left -= 1
                guard left > 0, let n = Node(k) else { return }
                if n.kind == .text { parts.append(n.value.isEmpty ? n.title : n.value) } else { walk(n.children, depth + 1) }
            }
        }
        walk(children, 0)
        return parts.joined(separator: "\n")
    }

    var secure: Bool { subrole == kAXSecureTextFieldSubrole }

    var kind: ElementKind? {
        switch role {
        case kAXButtonRole: return subrole == "AXTabButton" ? .tab : .button
        case "AXLink": return .link
        case kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole: return .field
        case kAXCheckBoxRole: return .checkbox
        case kAXRadioButtonRole: return subrole == "AXTabButton" ? .tab : .radio
        case kAXMenuButtonRole, kAXPopUpButtonRole: return .menu
        case kAXMenuItemRole: return .menuItem
        case kAXSliderRole, kAXIncrementorRole: return .slider
        case kAXDisclosureTriangleRole: return .button
        case kAXRowRole: return .row
        case kAXStaticTextRole: return .text
        case kAXImageRole: return .image
        default: return nil
        }
    }

    func name() -> String {
        let own = [title, desc].map(Text.collapse).first { !$0.isEmpty } ?? ""
        switch kind {
        case .text: return Text.collapse(value.isEmpty ? own : value)
        case .field:
            if !own.isEmpty { return own }
            if let t = AX.element(element, kAXTitleUIElementAttribute), let l = AX.string(t, kAXValueAttribute) ?? AX.string(t, kAXTitleAttribute), !l.isEmpty { return Text.collapse(l) }
            return Text.collapse(placeholder)
        case .menu:
            return own.isEmpty ? Text.collapse(value) : own
        case nil: return own
        default:
            if !own.isEmpty { return own }
            let inner = Self.innerText(children, depth: 0)
            return inner.isEmpty ? Text.collapse(help) : inner
        }
    }

    /// The text of a button or a line is often inside it.
    static func innerText(_ kids: [AXUIElement], depth: Int) -> String {
        guard depth < 5 else { return "" }
        var parts: [String] = []
        for k in kids.prefix(12) {
            guard let n = Node(k) else { continue }
            // In a Finder list the name of a file is an editable field.
            if n.role == kAXTextFieldRole, !n.secure, !n.value.isEmpty { parts.append(Text.collapse(Text.clip(n.value, 120))) } else if n.kind == .text { parts.append(Text.collapse(n.value.isEmpty ? n.title + n.desc : n.value)) } else {
                let own = n.kind == .image ? Text.collapse(n.desc) : ""
                let s = own.isEmpty ? innerText(n.children, depth: depth + 1) : own
                parts.append(s)
            }
            if parts.joined().count > 160 { break }
        }
        return Text.clip(parts.filter { !$0.isEmpty }.joined(separator: " "), 160)
    }
}

struct Walk {
    let window: CGRect
    let focused: AXUIElement?
    var elements: [ScreenElement] = []
    var refs: [Int: AXScreen.Ref] = [:]
    var url = ""
    var visited = 0
    var truncated = false
    /// The content of the page if the window is a browser.
    var web: AXUIElement?
    let deadline = Date().addingTimeInterval(1.8)
    private var later: [(AXUIElement, Int, Bool, Bool)] = []
    private var unrolling = false
    /// Lists and scrolling areas from which the parts of the window are chosen.
    private var columns: [(element: AXUIElement, frame: CGRect)] = []
    mutating func split() {
        // An almost empty window is read from the picture and needs no parts.
        guard elements.count >= 12 else { return }
        for (id, i) in Parts.mark(&elements, columns: columns.map(\.frame), in: window) {
            refs[id] = AXScreen.Ref(element: columns[i].element, kind: .part, name: elements[id - 1].label, frame: columns[i].frame.intersection(window))
        }
    }
    private var opened: AXUIElement?
    var files = false
    mutating func menu(_ m: AXUIElement) {
        opened = m
        for e in AX.elements(m, kAXChildrenAttribute).prefix(60) { if let n = Node(e), n.enabled, case let t = n.name(), !t.isEmpty { add(n, .menuItem, t, false) } }
    }
    mutating func pages() {
        unrolling = true
        for (e, d, dialog, quiet) in later { visit(e, depth: d, dialog: dialog, quiet: quiet) }
    }

    init(window: CGRect, focused: AXUIElement?) { self.window = window; self.focused = focused }

    mutating func visit(_ e: AXUIElement, depth: Int, dialog: Bool, quiet: Bool, page: Bool = false) {
        if elements.count >= AXScreen.maxElements || visited >= AXScreen.maxVisited || Date() > deadline { truncated = true; return }
        guard depth < 60, let n = Node(e) else { return }
        visited += 1
        if n.role == kAXMenuRole, let opened, CFEqual(opened, e) { return }
        if let f = n.frame, f.width > 0, f.height > 0, !f.intersects(window) { return }
        let dialog = dialog || n.role == kAXSheetRole || n.subrole.hasPrefix("AXApplicationDialog") || n.subrole.hasPrefix("AXApplicationAlert")
        if n.role == "AXWebArea", url.isEmpty { url = AX.url(e) ?? ""; web = e }
        // The page is read after the frame of the browser: on a long page the tabs would not fit otherwise, and there would be no way back to another one.
        if n.role == "AXWebArea", !page, !unrolling { later.append((e, depth, dialog, quiet)); return }

        if let f = n.frame, f.height > 150, f.width > 40, columns.count < 60, [kAXScrollAreaRole, kAXListRole, kAXOutlineRole, kAXTableRole, kAXGridRole].contains(n.role) { columns.append((e, f)) }
        let page = page || n.role == "AXWebArea"
        let first = elements.count
        defer { if page { for i in first..<elements.count { elements[i].inPage = true } } }
        var descend = true
        var quiet = quiet
        if let kind = n.kind {
            let name = n.name()
            let hasSize = (n.frame?.width ?? 0) > 1 && (n.frame?.height ?? 0) > 1
            switch kind {
            case .text:
                descend = false
                if !quiet, !name.isEmpty { add(n, .text, name, dialog) }
            case .image:
                // Finder icons cannot be pressed but can be opened.
                if hasSize, !name.isEmpty, !Set(AX.actions(e)).isDisjoint(with: [kAXPressAction, "AXOpen"]) { add(n, .image, name, dialog) }
            case .row:
                if hasSize, !name.isEmpty { add(n, .row, name, dialog); quiet = true }
            case .field:
                // In a Finder list the name of the file is already the name of the line; the field matters only when renaming.
                if hasSize, !(files && quiet && !(focused.map { CFEqual($0, e) } ?? false)) { add(n, .field, name, dialog) }
                descend = n.role == kAXComboBoxRole
            default:
                if hasSize || kind == .menuItem { add(n, kind, name, dialog) }
                // The inside of a menu is visible only when it is open.
                descend = kind == .menu
                quiet = true
            }
        } else if n.role == kAXUnknownRole, !quiet, n.children.isEmpty, (n.frame?.width ?? 0) > 1 {
            // Some apps show their lines and tabs this way.
            let own = n.name()
            if !own.isEmpty, own.count < 120 { add(n, .other, own, dialog) }
        } else if n.role == kAXGroupRole, !quiet {
            let own = n.name()
            if !own.isEmpty, own.count < 120, AX.actions(e).contains(kAXPressAction) { add(n, .other, own, dialog) }
        }
        guard descend else { return }
        var kids = n.children
        if n.role == kAXTableRole || n.role == kAXOutlineRole {
            let rows = AX.elements(e, kAXVisibleRowsAttribute)
            if !rows.isEmpty { kids = rows }
        } else if n.role == kAXListRole {
            let seen = AX.elements(e, kAXVisibleChildrenAttribute)
            if !seen.isEmpty { kids = seen }
        }
        for k in kids { visit(k, depth: depth + 1, dialog: dialog, quiet: quiet, page: page) }
    }

    mutating func add(_ n: Node, _ kind: ElementKind, _ name: String, _ dialog: Bool) {
        let id = elements.count + 1
        let isFocused = focused.map { CFEqual($0, n.element) } ?? false
        // The fields of letters and documents are sent whole: otherwise the model would not see mistakes further from the start.
        let long = kind == .field && !n.secure && (n.role == kAXTextAreaRole || isFocused)
        let full = kind == .text ? "" : long ? n.fullText : n.value
        let limit = long ? 12_000 : 500
        var item = ScreenElement(
            id: id, kind: kind, label: kind == .text ? name : Text.clip(name, 200), value: full.count > limit ? String(full.prefix(limit)) : full,
            hint: Text.clip(n.placeholder.isEmpty ? n.help : n.placeholder, 100), focused: isFocused, enabled: n.enabled, secure: n.secure,
            multiline: n.role == kAXTextAreaRole, inDialog: dialog, x: Int(n.frame?.minX ?? 0), y: Int(n.frame?.minY ?? 0))
        if let f = n.frame, f.width < 100_000, f.height < 100_000 { item.width = Int(f.width); item.height = Int(f.height) }
        item.clipped = kind == .field && full.count > limit
        elements.append(item)
        refs[id] = AXScreen.Ref(element: n.element, kind: kind, name: name, frame: n.frame ?? .zero)
    }
}

// MARK: - AX helpers

enum AX {
    static func raw(_ e: AXUIElement, _ a: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
    }
    static func string(_ e: AXUIElement, _ a: String) -> String? { raw(e, a) as? String }
    static func bool(_ e: AXUIElement, _ a: String) -> Bool? { raw(e, a) as? Bool }
    static func element(_ e: AXUIElement, _ a: String) -> AXUIElement? {
        guard let v = raw(e, a), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }
    static func elements(_ e: AXUIElement, _ a: String) -> [AXUIElement] { raw(e, a) as? [AXUIElement] ?? [] }
    static func actions(_ e: AXUIElement) -> [String] {
        var v: CFArray?
        return AXUIElementCopyActionNames(e, &v) == .success ? (v as? [String] ?? []) : []
    }
    static func isSettable(_ e: AXUIElement, _ a: String) -> Bool {
        var b: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(e, a as CFString, &b) == .success && b.boolValue
    }
    static func url(_ e: AXUIElement) -> String? {
        let v = raw(e, kAXURLAttribute)
        return (v as? URL)?.absoluteString ?? (v as? String)
    }
    static func text(_ v: AnyObject) -> String {
        if let s = v as? String { return s }
        if CFGetTypeID(v) == AXValueGetTypeID() { return "" }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }
    static func rect(_ p: AnyObject, _ s: AnyObject) -> CGRect? {
        guard CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var o = CGPoint.zero, z = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &o), AXValueGetValue(s as! AXValue, .cgSize, &z) else { return nil }
        return CGRect(origin: o, size: z)
    }
    static func frame(_ e: AXUIElement) -> CGRect? {
        guard let p = raw(e, kAXPositionAttribute), let s = raw(e, kAXSizeAttribute) else { return nil }
        return rect(p, s)
    }
}
