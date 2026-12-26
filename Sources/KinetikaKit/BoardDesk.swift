import AppKit
import ApplicationServices
import KinetikaCore

/// How long the work on the board takes. What is drawn is not written here.
public enum BoardLog {
    public static func add(_ s: String) {
        let d = UserDefaults.standard, t = Date().formatted(.iso8601.time(includingFractionalSeconds: false))
        d.set(Array(((d.stringArray(forKey: "boardLog") ?? []) + ["\(t) \(s)"]).suffix(60)), forKey: "boardLog")
    }
}

/// What was last drawn on the board. Every request gets its own `AXScreen`, and "undo" is usually a request of its own, so this is kept apart.
final class BoardPast: @unchecked Sendable {
    typealias Drawn = (before: BoardRead, after: BoardRead, steps: Int)
    static let shared = BoardPast()
    private let lock = NSLock()
    private var kept: Drawn?
    var drawn: Drawn? { get { lock.withLock { kept } } set { lock.withLock { kept = newValue } } }

    /// One request may take several drawings (it draws, looks and repairs), and "undo" takes back all of them.
    struct Work {
        private var first: Drawn?, unfinished = false
        mutating func begin(_ now: BoardRead) {
            // The user has changed something in between: that is not ours to take back.
            if let f = first, unfinished || f.after.items == now.items { first = (f.before, now, f.steps) } else { first = (now, now, 0) }
            unfinished = true
        }
        mutating func end(_ after: BoardRead, steps: Int) -> Drawn {
            let d: Drawn = (first?.before ?? after, after, (first?.steps ?? 0) + steps)
            first = d; unfinished = false
            return d
        }
    }
}

/// Excalidraw: the board is painted like a picture, so it is read by copying it, and drawn on with its own real tools.
extension AXScreen {
    struct Canvas { var pid: pid_t, web: AXUIElement, frame: CGRect, place: String, zoom: Double }
    /// How places on the board match the screen.
    struct Mapping {
        var o: CGPoint, k: CGFloat
        func screen(_ p: CGPoint) -> CGPoint { CGPoint(x: o.x + p.x * k, y: o.y + p.y * k) }
        func scene(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - o.x) / k, y: (p.y - o.y) / k) }
        func screen(_ r: CGRect) -> CGRect { CGRect(origin: screen(r.origin), size: CGSize(width: r.width * k, height: r.height * k)) }
    }
    /// "parts": shapes appear at once, without drawing them with the mouse (the user may choose this later).
    var boardDrawn: BoardPast.Drawn? { get { BoardPast.shared.drawn } set { BoardPast.shared.drawn = newValue } }
    static var byHand: Bool { UserDefaults.standard.string(forKey: "boardStyle") != "parts" }

    /// The open board; if it is still loading, wait a little.
    func canvas(within s: Double = 0) async -> Canvas? {
        let t = Date()
        repeat {
            if let r = try? read(), Risk.isBoard(r.state), let web = r.web, let f = AX.frame(web), f.width > 300, r.state.elements.count >= 8 {
                // "60%": a button or a menu, in any language.
                let z = r.state.elements.lazy.filter { ![.text, .field].contains($0.kind) }.compactMap { e in e.name.range(of: #"\d{1,4}(?=\s?%$)"#, options: .regularExpression).flatMap { Double(e.name[$0]) } }.first ?? 100
                return Canvas(pid: r.pid, web: web, frame: f.intersection(r.window), place: String(r.state.url.prefix { $0 != "?" }), zoom: z / 100)
            }
            if Task.isCancelled || s == 0 { return nil }
            try? await Task.sleep(for: .milliseconds(120))
        } while Date().timeIntervalSince(t) < s
        return nil
    }
    private func alive(_ c: Canvas) -> Bool { !Task.isCancelled && NSWorkspace.shared.frontmostApplication?.processIdentifier == c.pid && !IsSecure.on }
    /// The keyboard has to belong to the board and not to the address bar or some field.
    private func ready(_ c: Canvas) async -> Bool {
        let app = AXUIElementCreateApplication(c.pid)
        for k in 0..<4 {
            guard alive(c) else { return false }
            if let f = AX.element(app, kAXFocusedUIElementAttribute), Self.related(f, c.web) {
                guard Node(f)?.kind == .field else { return true }
                // Words are still being typed: finish them, the text stays.
                _ = Keyboard.press(KeyChord("escape")!)
            } else if k == 0 { AXUIElementSetAttributeValue(c.web, kAXFocusedAttribute as CFString, kCFBooleanTrue) }
            else { _ = Hand.shared.click(CGPoint(x: c.frame.midX, y: c.frame.maxY - 24), pid: c.pid, signature: "") }
            try? await Task.sleep(for: .milliseconds(60))
        }
        return false
    }
    private func key(_ k: String, _ c: Canvas) -> Bool { alive(c) && Keyboard.press(KeyChord(k)!, hold: 5_000) }
    private func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms), tolerance: .zero) }

    /// Copies what is selected. nil: nothing.
    private func copied(_ c: Canvas, within ms: Int) async -> [BoardItem]? {
        // The clipboard is not cleared: the board may still be reading what was just put there. The counter shows a new entry.
        let p = NSPasteboard.general, mark = p.changeCount
        guard key("cmd+c", c) else { return nil }
        for _ in 0..<(ms / 6) {
            await pause(6)
            if p.changeCount != mark, let s = p.string(forType: .string) { boardRaw = s; return BoardRead.items(s) }
        }
        return nil
    }
    private func lay(_ s: String) {
        let i = NSPasteboardItem(); i.setString(s, forType: .string); i.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
        NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([i])
    }
    /// Shows the board the place where something will be put. Sometimes the browser does not notice a silent mouse move; then a short stroke with the laser helps, which leaves nothing on the board.
    private func aim(_ p: CGPoint, _ c: Canvas) async -> Bool {
        guard boardLaser else { return Hand.shared.hover(p, pid: c.pid) }
        guard key("k", c), await Hand.shared.pull([CGPoint(x: p.x - 8, y: p.y - 8), CGPoint(x: p.x - 3, y: p.y - 3), p], pid: c.pid, step: 6, ok: { alive(c) }, follow: { _ in }) else { return false }
        return key("v", c)
    }
    /// Puts a thing so that its middle is at `p`, and waits until the board really has it.
    /// `right`: whether it is really the one; a late copy may put the earlier thing on the clipboard.
    private func drop(_ json: String, at p: CGPoint, _ c: Canvas, right: ([BoardItem]) -> Bool) async -> [BoardItem]? {
        guard key("escape", c) else { return nil }
        tries: for _ in 0..<3 {
            lay(json)
            guard await aim(p, c) else { return nil }
            await pause(10)
            guard key("cmd+v", c) else { return nil }
            for wait in [28, 25, 40, 80, 150, 250] {
                await pause(wait)
                // A late copy may still return the earlier thing: leave it alone and wait for ours.
                if let i = await copied(c, within: 45), !i.isEmpty, !i.contains(where: { boardLaid.contains($0.id) }) {
                    if right(i) { boardLaid.formUnion(i.map(\.id)); return i }
                    BoardLog.add("the wrong thing or place, trying again")
                    boardLaser = true
                    guard key("delete", c) else { return nil }
                    await pause(60)
                    continue tries
                }
                guard alive(c) else { return nil }
            }
        }
        let f = AX.element(AXUIElementCreateApplication(c.pid), kAXFocusedUIElementAttribute)
        BoardLog.add("not put: focus \(f.flatMap { Node($0) }.map { $0.kind?.rawValue ?? "?" } ?? "none"), on the board \(f.map { Self.related($0, c.web) } ?? false), on the clipboard \(NSPasteboard.general.string(forType: .string)?.count ?? -1)")
        return nil
    }
    private func everything(_ c: Canvas) async -> [BoardItem]? {
        for wait in [150, 700] {
            guard await ready(c), key("cmd+a", c) else { return nil }
            if let i = await copied(c, within: wait) { return i }
            // After a menu or a button the board does not hear copying until it is clicked.
            guard key("escape", c), Hand.shared.click(CGPoint(x: c.frame.midX, y: c.frame.maxY - 24), pid: c.pid, signature: "") else { return nil }
            await pause(40)
        }
        // "Empty" is said only when it is certain: an invisible dot put there has to be the only thing.
        guard await drop(BoardPlan.dot, at: CGPoint(x: free(c).midX, y: free(c).midY), c, right: { $0.count == 1 && $0[0].rect.width < 4 }) != nil else { BoardLog.add("could not read the board"); return nil }
        guard key("delete", c) else { return nil }
        await pause(15)
        guard key("cmd+a", c) else { return nil }
        return await copied(c, within: 150) ?? (alive(c) ? [] : nil)
    }

    // MARK: Reading

    public func whiteboard(fresh: Bool) async -> [String]? {
        guard let r = current, Risk.isBoard(r.state), !r.state.elements.contains(where: \.inDialog), let c = await canvas() else { return nil }
        let t = Date(), clip = Keyboard.Clipboard("")
        defer { clip.restore(force: true) }
        await beforeKeys()
        guard await ready(c) else { return nil }
        // What the user selected: that is what they call "this".
        let chosen = fresh ? Set((await copied(c, within: 90) ?? []).map(\.id)) : []
        guard let all = await everything(c) else { return nil }
        _ = key("escape", c)
        let b = BoardRead(place: c.place, items: all, chosen: chosen.count < all.count || all.count == 1 ? chosen : [])
        boardSeen = b
        BoardLog.add("read \(all.count) in \(Self.ms(t))")
        return b.lines + ["The window shows a part about \(Int(free(c).width / c.zoom)) wide and \(Int(free(c).height / c.zoom)) high (zoom \(Int(c.zoom * 100)) %)."]
    }

    // MARK: The place on the screen

    /// Where on the board it is possible to draw: its own buttons are at the sides and at the top.
    private func free(_ c: Canvas) -> CGRect {
        let left: CGFloat = c.frame.width > 1000 ? 250 : 80
        return CGRect(x: c.frame.minX + left, y: c.frame.minY + 84, width: c.frame.width - left - 40, height: c.frame.height - 84 - 74)
    }
    private func measure(_ c: Canvas) async -> Mapping? {
        if let m = await gauge(c) { return m }
        guard !boardLaser, alive(c) else { return nil }
        boardLaser = true
        return await gauge(c)
    }
    private func gauge(_ c: Canvas) async -> Mapping? {
        let f = free(c), spots = [CGPoint(x: f.minX + 30, y: f.minY + 20), CGPoint(x: f.maxX - 30, y: f.maxY - 20)]
        var at: [CGPoint] = []
        for p in spots {
            guard let i = await drop(BoardPlan.dot, at: p, c, right: { $0.count == 1 && $0[0].rect.width < 4 }), key("delete", c) else { return nil }
            await pause(8)
            let got = CGPoint(x: i[0].rect.midX, y: i[0].rect.midY)
            at.append(got)
        }
        let k = hypot(spots[1].x - spots[0].x, spots[1].y - spots[0].y) / max(0.01, hypot(at[1].x - at[0].x, at[1].y - at[0].y))
        guard k > 0.02, k < 40 else { BoardLog.add("strange scale \(k)"); return nil }
        return Mapping(o: CGPoint(x: spots[0].x - at[0].x * k, y: spots[0].y - at[0].y * k), k: k)
    }
    /// Moves the board and zooms out so that everything that will be touched is visible.
    private func show(_ need: CGRect, _ c: Canvas, _ m: Mapping, zoom: Double) async -> Mapping? {
        var m = m, z = zoom
        for _ in 0..<4 {
            let f = free(c), r = m.screen(need)
            if f.insetBy(dx: -4, dy: -4).contains(r) { return m }
            let fit = min(f.width / max(1, r.width), f.height / max(1, r.height))
            if fit < 1 {
                let n = min(12, max(1, Int(((z - max(0.1, z * fit * 0.97)) / 0.1).rounded(.up))))
                for _ in 0..<n { guard key("cmd+-", c) else { return nil } }
                z = max(0.1, z - 0.1 * Double(n)); await pause(120)
            } else {
                guard Hand.shared.pan(CGPoint(x: f.midX, y: f.midY), dx: f.midX - r.midX, dy: f.midY - r.midY, pid: c.pid) else { return nil }
                await pause(120)
            }
            guard let again = await measure(c) else { return nil }
            m = again
        }
        if free(c).insetBy(dx: -40, dy: -40).contains(m.screen(need)) { return m }
        BoardLog.add("did not fit: scale \(m.k), guessed \(z), needs \(m.screen(need)), has \(free(c))")
        return nil
    }

    // MARK: Drawing

    /// Places from the beginning to the end: it speeds up and stops gently.
    /// `quick`: a big diagram has many shapes, so each one is drawn faster.
    private static func way(_ a: CGPoint, _ b: CGPoint, quick: Bool = false) -> [CGPoint] {
        let n = quick ? 6 : max(8, min(16, Int(hypot(b.x - a.x, b.y - a.y) / 22)))
        return (0...n).map { let t = Double($0) / Double(n), k = t * t * (3 - 2 * t); return CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k) }
    }
    /// A free line in even little steps: a straight edge is drawn and not jumped over.
    private static func even(_ p: [CGPoint]) -> [CGPoint] {
        let all = zip(p, p.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }, gap = max(9, all / 70)
        var out = [p[0]]
        for q in p.dropFirst() {
            let a = out[out.count - 1], d = hypot(q.x - a.x, q.y - a.y), n = Int(d / gap)
            if n == 0, q != p.last { continue }
            for k in 1...max(1, n) { let t = CGFloat(k) / CGFloat(max(1, n)); out.append(CGPoint(x: a.x + (q.x - a.x) * t, y: a.y + (q.y - a.y) * t)) }
        }
        return out
    }
    private func pull(_ w: [CGPoint], _ c: Canvas, step: Int = 11) async -> Bool {
        var to = Cue(text: L("Drawing"), at: w[0]); to.hurry = true
        await point(to)
        guard alive(c) else { return false }
        return await Hand.shared.pull(w, pid: c.pid, step: step, ok: { alive(c) }) { p in var q = Cue(text: "", at: p); q.pulls = true; await point(q) }
    }

    /// The thing just drawn: the board leaves it selected. If not, the tool is locked: unlock it, and lock it again at the end.
    private func fresh(_ c: Canvas, at p: CGPoint) async -> BoardItem? {
        for ms in [120, 300] { if let i = await copied(c, within: ms), i.count == 1 { note(i[0]); return i[0] } }
        guard key("v", c), Hand.shared.click(p, pid: c.pid, signature: "") else { return nil }
        await pause(30)
        guard let i = await copied(c, within: 300), i.count == 1 else { return nil }
        if !boardLocked { boardLocked = true; _ = key("q", c) }
        note(i[0])
        return i[0]
    }
    /// Which colours the user's pen had: they are put back after the work.
    private func note(_ i: BoardItem) { if boardPen == nil { boardPen = (i.stroke, i.isShape ? i.fill : "transparent") } }

    private func draw(_ s: BoardPlan.Shape, _ c: Canvas, _ m: Mapping) async -> Bool {
        let r = m.screen(s.rect), mid = CGPoint(x: r.midX, y: r.midY)
        // The board does not accept dragging out a tiny thing (it takes it for a click), so it is simply put there.
        let words = if case .text = s.form { true } else { false }
        if Self.byHand, words || max(r.width, r.height) >= 26 {
            switch s.form {
            case .box, .oval, .diamond:
                let tool = s.form == .box ? "r" : s.form == .oval ? "o" : "d", end = CGPoint(x: r.maxX, y: r.maxY)
                guard key(tool, c), await pull(Self.way(r.origin, end, quick: boardQuick), c) else { return false }
                // Only after seeing that the board really has the shape is it replaced by an exact one: otherwise a second one would be left underneath.
                var drawn = await fresh(c, at: CGPoint(x: r.minX, y: r.midY))
                if drawn == nil, alive(c) {
                    // The board did not accept the direct mouse: borrow the real one.
                    guard key("escape", c), key(tool, c), await Hand.shared.drag(from: r.origin, to: end, ok: { alive(c) }) == .done else { return false }
                    drawn = await fresh(c, at: CGPoint(x: r.minX, y: r.midY))
                }
                guard drawn != nil, key("delete", c) else { return false }
            case .path(let lines):
                guard key("p", c) else { return false }
                for l in lines { guard await pull(Self.even(l.map(m.screen)), c, step: 7) else { return false }; await pause(40) }
                // A line drawn by hand is replaced by the same one, only exact and in its colour.
                for _ in lines { guard key("cmd+z", c) else { return false } }
                guard key("v", c) else { return false }
            case .text: await point(Cue(text: L("Typing"), at: CGPoint(x: r.minX, y: r.maxY)))
            }
        } else { await point(Cue(text: L("Drawing"), at: mid)) }
        guard alive(c) else { return false }
        let ink = s.tint == .white ? "#1e1e1e" : BoardInk.stroke(s.tint)
        let there = await drop(BoardPlan.paste(s), at: mid, c) { i in
            guard i.allSatisfy({ $0.stroke == ink && $0.filled == s.filled }) else { return false }
            if case .path(let p) = s.form { return i.count == p.count && i[0].kind != .box }
            return i.count == 1 && i[0].text == s.text && abs(i[0].rect.midX - s.rect.midX) < 14
        }
        if there != nil { return true }
        return alive(c)
    }

    private func join(_ a: CGPoint, _ b: CGPoint, _ l: BoardPlan.Link, _ c: Canvas) async -> Bool {
        // A line between shapes is an arrow without a head: then it moves together with them.
        var loose = false; if case .at = l.from, case .at = l.to { loose = true }
        let bare = !l.arrow && !loose, tool = l.arrow || bare ? "a" : "l"
        if bare, boardStyle != l.tint {
            guard await drop(BoardPlan.headless(l.tint), at: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), c, right: { $0.count == 1 && $0[0].isLink }) != nil, key("cmd+option+c", c) else { return false }
            await pause(15)
            guard key("delete", c) else { return false }
            await pause(10)
            boardStyle = l.tint
        }
        if hypot(b.x - a.x, b.y - a.y) < 26 {
            // The board takes a short drag for a click and joins everything into one line: so two clicks and an end.
            await point(Cue(text: L("Drawing"), at: a))
            guard key(tool, c), Hand.shared.click(a, pid: c.pid, signature: "") else { return false }
            await pause(25)
            guard alive(c), Hand.shared.hover(b, pid: c.pid) else { return false }
            await pause(15)
            guard alive(c), Hand.shared.click(b, pid: c.pid, signature: "") else { return false }
            await pause(25)
            guard key("escape", c) else { return false }
        } else { guard key(tool, c), await pull(Self.way(a, b, quick: boardQuick), c) else { return false } }
        guard let i = await fresh(c, at: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)) else { return false }
        if bare { guard key("cmd+option+v", c) else { return false }; await pause(20) }
        else if BoardInk.name(boardInk ?? i.stroke) != l.tint { guard await paint(l.tint, fill: false, c) else { return false }; boardInk = BoardInk.stroke(l.tint) }
        if !l.text.isEmpty { guard await write(l.text, c) else { return false } }
        return true
    }
    /// The words of the selected shape or arrow: replaces the old ones.
    private func write(_ t: String, _ c: Canvas) async -> Bool {
        guard key("return", c) else { return false }
        let app = AXUIElementCreateApplication(c.pid)
        // Types only when it is certain that the field for the words has opened: otherwise the letters would be keys for tools.
        guard await wait(0.8, { AX.element(app, kAXFocusedUIElementAttribute).flatMap { Node($0) }?.kind == .field ? true : nil }) != nil else { return false }
        guard key("cmd+a", c) else { return false }
        if t.isEmpty { guard key("delete", c) else { return false } } else { guard await Keyboard.type(t) else { return false } }
        await pause(20)
        guard key("escape", c) else { return false }
        await pause(25)
        return true
    }
    private func paint(_ t: Tint?, fill: Bool, _ c: Canvas) async -> Bool {
        let app = AXUIElementCreateApplication(c.pid), was = AX.element(app, kAXFocusedUIElementAttribute)
        guard key(fill ? "g" : "s", c) else { return false }
        // The letter is pressed only when the colours have opened: otherwise it would switch on some tool.
        guard await wait(0.7, { AX.element(app, kAXFocusedUIElementAttribute).map { e in was.map { !CFEqual(e, $0) } ?? true } == true ? true : nil }) != nil else { return false }
        await pause(25)
        guard key(t.map { BoardInk.key($0, fill: fill) } ?? "q", c) else { return false }
        await pause(30)
        guard key("escape", c) else { return false }
        await pause(30)
        return true
    }

    /// Where a thing can be picked up: first the words or the inside, then the edges.
    private static func grips(_ i: BoardItem) -> [CGPoint] {
        let r = i.rect
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + r.width * x, y: r.minY + r.height * y) }
        switch i.kind {
        case .arrow, .line: return [0.5, 0.35, 0.65].map { CGPoint(x: i.a.x + (i.b.x - i.a.x) * $0, y: i.a.y + (i.b.y - i.a.y) * $0) }
        case .box, .frame: return (i.filled || !i.text.isEmpty ? [p(0.5, 0.5)] : []) + [p(0.25, 0), p(0, 0.6), p(1, 0.4), p(0.75, 1)]
        case .oval, .diamond: return (i.filled || !i.text.isEmpty ? [p(0.5, 0.5)] : []) + [p(0.5, 0), p(0, 0.5), p(1, 0.5), p(0.5, 1)]
        default: return [p(0.5, 0.5), p(0.3, 0.4), p(0.7, 0.6), p(0.5, 0.05), p(0.05, 0.5)]
        }
    }
    /// Selects one thing and makes sure that it is the right one. Returns the place where it was picked up.
    private func grab(_ i: BoardItem, _ c: Canvas, _ m: Mapping, tap text: String) async -> CGPoint? {
        for (n, g) in Self.grips(i).enumerated() {
            let p = m.screen(g)
            _ = key("escape", c)
            await point(Cue(text: text, at: p, taps: n == 0))
            guard alive(c), Hand.shared.click(p, pid: c.pid, signature: "") else { return nil }
            await pause(20)
            if let got = await copied(c, within: 140), got.contains(where: { $0.id == i.id }), got.count == 1 || !i.groups.isEmpty && got.allSatisfy({ $0.groups.last == i.groups.last }) { return p }
        }
        return nil
    }

    func drawBoard(_ text: String) async -> ActionResult {
        let t = Date()
        guard let c = await canvas(within: 12) else { return Task.isCancelled ? .stale("Stopped.") : .failed("No open Excalidraw board was found here. Open https://excalidraw.com and wait until it is loaded.") }
        let clip = Keyboard.Clipboard("")
        defer { clip.restore(force: true) }
        await beforeKeys()
        guard await ready(c) else { return halted(c, "The keyboard does not reach the board: a dialog may be open there.") }
        // The numbers are those of the board that the model saw.
        guard let now = await everything(c) else { return halted(c, "The board could not be read.") }
        let before = BoardRead(place: c.place, items: now)
        var seen = boardSeen.flatMap { $0.place == c.place ? $0 : nil } ?? before
        let ugly = before.faults.count
        var plan = BoardPlan(text, on: seen), raw = boardRaw
        guard !plan.isEmpty else { return .failed(plan.bad.isEmpty ? "Everything there is already as you asked." : "These lines were not understood: " + PlannerWire.said(plan.bad.prefix(4).joined(separator: "; "))) }
        boardWork.begin(before)
        var steps = 0, wrong: [String] = [], painted = (ink: false, paper: false)
        boardLaser = ProcessInfo.processInfo.environment["KINETIKA_LASER"] != nil
        boardLocked = false; boardInk = nil; boardPen = nil; boardStyle = nil
        if plan.clear {
            await point(Cue(text: L("Clearing"), at: CGPoint(x: free(c).midX, y: free(c).midY)))
            if !now.isEmpty { guard key("delete", c) else { return halted(c, "") }; steps += 1 }
        }
        _ = key("escape", c)
        guard var m = await measure(c) else { return halted(c, "The place on the board could not be found.") }
        let start = m.k
        var rects: [String: CGRect] = [:], live: [String: BoardItem] = [:]
        if !plan.clear { for i in now { rects[i.id] = i.rect; live[i.id] = i } }
        // On an empty board the drawing goes into the middle of the visible part.
        if live.isEmpty, !plan.bounds.isNull { let f = m.scene(CGPoint(x: free(c).midX, y: free(c).midY)); plan.shift((f.x - plan.bounds.midX).rounded(), (f.y - plan.bounds.midY).rounded()) }
        var need = plan.bounds
        for i in plan.delete + plan.changes.map(\.id) { if let r = rects[i] { need = need.union(r) } }
        for ch in plan.changes { if let o = ch.origin, let r = rects[ch.id] { need = need.union(CGRect(origin: o, size: ch.size ?? r.size)) } }
        for l in plan.links { for case .old(let i) in [l.from, l.to] { if let r = rects[i] { need = need.union(r) } } }
        // If the whole board fits too, show all of it: then it can be seen what is joined to what.
        let whole = plan.clear ? need : rects.values.reduce(need) { $0.union($1) }
        // A big correction: first words and erasing by hand, and then places and sizes all together.
        let big = plan.isBig && !plan.clear, all = plan
        var edit: BoardEdit?
        if big {
            guard let e = BoardEdit(plan, raw) else { return halted(c, "These changes could not be worked out.") }
            edit = e; need = need.union(e.bounds)
            plan.changes = plan.changes.filter { $0.text != nil }.map { var x = $0; x.origin = nil; x.size = nil; x.tint = nil; x.filled = nil; x.font = nil; return x }
        }
        if !big, !need.isNull, whole.width * m.k / max(0.1, c.zoom) * 0.5 < free(c).width, whole.height * m.k / max(0.1, c.zoom) * 0.5 < free(c).height { need = whole }
        if !need.isNull { guard let n = await show(need, c, m, zoom: c.zoom) else { return halted(c, "The drawing does not fit into the visible part of the board.") }; m = n }

        for id in plan.delete { guard let i = live[id] else { continue }
            guard await grab(i, c, m, tap: L("Erasing")) != nil, key("delete", c) else { if alive(c) { continue }; return halted(c, "") }
            live[id] = nil; rects[id] = nil; steps += 1
        }
        // First what does not move: when a shape has moved, its lines shift and would not be found in the old place.
        let still = { (x: BoardPlan.Change) in x.origin == nil && x.size == nil }
        for ch in plan.changes.filter(still) + plan.changes.filter({ !still($0) }) { guard var i = live[ch.id] else { continue }
            guard let p = await grab(i, c, m, tap: L("Editing")) else { if alive(c) { wrong.append("\(seen.number(ch.id) ?? 0) could not be picked up"); continue }; return halted(c, "") }
            if let o = ch.origin {
                let d = CGPoint(x: p.x + (o.x - i.rect.minX) * m.k, y: p.y + (o.y - i.rect.minY) * m.k)
                guard await pull(Self.way(p, d), c) else { return halted(c, "") }
                i.rect.origin = o; steps += 1
            }
            if let z = ch.size {
                // By the handle at the corner: it is a little outside the edge of the shape.
                let a = m.screen(CGPoint(x: i.rect.maxX, y: i.rect.maxY)), q = CGPoint(x: a.x + 6, y: a.y + 6)
                guard await pull(Self.way(q, CGPoint(x: q.x + (z.width - i.rect.width) * m.k, y: q.y + (z.height - i.rect.height) * m.k)), c) else { return halted(c, "") }
                i.rect.size = z; steps += 1
            }
            if let x = ch.text { guard await write(x, c) else { return halted(c, "The words of \(seen.number(ch.id) ?? 0) could not be opened.") }; steps += 2 }
            if ch.tint != nil || ch.filled != nil {
                let tint = ch.tint ?? BoardInk.name(i.stroke), fill = ch.filled ?? i.filled
                if ch.tint != nil { guard await paint(tint, fill: false, c) else { return halted(c, "") }; steps += 1; painted.ink = true; boardInk = BoardInk.stroke(tint) }
                if fill || ch.filled != nil { guard await paint(fill ? tint : nil, fill: true, c) else { return halted(c, "") }; steps += 1; painted.paper = true }
            }
            live[ch.id] = i; rects[ch.id] = i.rect
        }
        if big {
            if !all.delete.isEmpty || !plan.changes.isEmpty {
                _ = key("escape", c)
                guard await everything(c) != nil else { return halted(c, "") }
                raw = boardRaw; edit = BoardEdit(all, raw)
            }
            guard let e = edit, let ids = await swap(e, raw, c, m) else { return halted(c, "The things could not be changed together; the board is as it was.") }
            steps += 2
            for (o, i) in ids { live[o] = nil; rects[o] = nil; live[i.id] = i; rects[i.id] = i.rect }
            for k in plan.links.indices {
                if case .old(let o) = plan.links[k].from, let i = ids[o] { plan.links[k].from = .old(i.id) }
                if case .old(let o) = plan.links[k].to, let i = ids[o] { plan.links[k].to = .old(i.id) }
            }
            plan.changes = []; plan.delete = []; plan.scales = []; plan.moves = []
            seen = BoardRead(place: c.place, items: e.items.compactMap { x in ids[x.id] })
        }
        let made = Date()
        boardQuick = plan.shapes.count + plan.links.count > 14
        for s in plan.shapes { guard await draw(s, c, m) else { return halted(c, "") }; steps += Self.byHand ? 3 : 1 }
        func place(_ e: BoardPlan.End) -> CGRect? { switch e { case .old(let i): rects[i]; case .new(let k): plan.shapes[k].rect; case .at(let p): CGRect(origin: p, size: .zero) } }
        func tie(_ l: BoardPlan.Link) async -> Bool {
            guard let f = place(l.from), let g = place(l.to) else { return true }
            var (a, b) = BoardPlan.edges(f, g)
            if case .at(let p) = l.from { a = p }; if case .at(let p) = l.to { b = p }
            steps += l.text.isEmpty ? 1 : 3
            return await join(m.screen(a), m.screen(b), l, c)
        }
        for l in plan.links { guard await tie(l) else { return halted(c, "") } }
        let done = Date()
        _ = key("escape", c)
        guard var end = await everything(c) else { return halted(c, "") }
        // If a stroke of our own was left after drawing, erase it.
        let look = plan.review(before: seen, after: BoardRead(place: c.place, items: end)), rest = look.extra
        if !rest.isEmpty || !look.broken.isEmpty, rest.count < 6, look.broken.count < 6 {
            for i in rest { if await grab(i, c, m, tap: L("Tidying")) != nil { _ = key("delete", c); await pause(10) } }
            // Arrows that did not stick are drawn again, this time more slowly.
            boardQuick = false
            for k in look.broken { guard await tie(plan.links[k]) else { return halted(c, "") } }
            BoardLog.add("leftovers \(rest.count), drawn again \(look.broken.count)")
            _ = key("escape", c)
            guard let again = await everything(c) else { return halted(c, "") }
            end = again
        }
        await giveBack(c, painted: painted)
        _ = key("escape", c)
        // The view was zoomed out or sizes changed: at the end show the whole board as big as possible.
        if m.k < start * 0.98 || !all.scales.isEmpty || all.changes.contains(where: { $0.font != nil || $0.size != nil }) { _ = key("shift+1", c) }
        let after = BoardRead(place: c.place, items: end)
        boardSeen = after
        boardDrawn = boardWork.end(after, steps: steps)
        wrong += plan.missing(before: seen, after: after)
        BoardLog.add("drew \(plan.shapes.count) shapes, \(plan.links.count) links, changed \(all.changes.count)\(big ? " together, scaled \(all.scales.count)" : ""), erased \(all.delete.count) in \(Self.ms(t)) (getting ready \(Int(made.timeIntervalSince(t) * 1000)), drawing \(Int(done.timeIntervalSince(made) * 1000))), failed \(wrong.count)")
        let bad = plan.bad.isEmpty ? "" : " These lines were not understood: " + PlannerWire.said(plan.bad.prefix(4).joined(separator: "; ")) + "."
        if !wrong.isEmpty { return .failed("Drawn, except: \(wrong.prefix(8).joined(separator: "; ")).\(bad) Look at the board lines and send only what is still wrong.") }
        // Look at it like a person: whether anything sticks out or lies on top of something.
        let faults = after.faults
        if faults.count > 0, faults.count > ugly || !all.changes.isEmpty || big { return .failed("Drawn, but it does not look right: \(faults.prefix(12).joined(separator: "; ")).\(bad) Repair just that, with the numbers and places from the board lines.") }
        return bad.isEmpty ? .done : .failed("The rest is drawn." + bad)
    }
    /// The corrected board is put in place of the old one, exactly there. nil: it did not work, the old one is back.
    private func swap(_ e: BoardEdit, _ raw: String, _ c: Canvas, _ m: Mapping) async -> [String: BoardItem]? {
        // The pointer visits what it corrects.
        let seen = e.items.filter { i in e.touched.contains(i.id) && !i.isLink }
        for i in seen.enumerated().filter({ $0.offset % max(1, seen.count / 6) == 0 }).map(\.element).prefix(7) {
            var q = Cue(text: L("Editing"), at: m.screen(CGPoint(x: i.rect.midX, y: i.rect.midY))); q.hurry = true
            await point(q)
        }
        var p = m.screen(CGPoint(x: e.bounds.midX, y: e.bounds.midY)), changes = 0
        guard alive(c), await ready(c), key("cmd+a", c), key("delete", c) else { return nil }
        changes += 1; await pause(20)
        for _ in 0..<3 {
            guard let got = await drop(e.json, at: p, c, right: { $0.count == e.items.count }) else { break }
            changes += 1
            let off = CGPoint(x: got[0].rect.midX - e.items[0].rect.midX, y: got[0].rect.midY - e.items[0].rect.midY)
            if abs(off.x) < 3, abs(off.y) < 3 { return Dictionary(zip(e.items.map(\.id), got), uniquingKeysWith: { a, _ in a }) }
            BoardLog.add("the corrected board landed off by \(Int(off.x)) \(Int(off.y))")
            guard key("delete", c) else { break }
            changes += 1; await pause(40)
            p = CGPoint(x: p.x - off.x * m.k, y: p.y - off.y * m.k)
        }
        // It did not work: put back what was there.
        BoardLog.add("replacing failed, putting it back")
        let want = Set((BoardRead.items(raw) ?? []).map(\.id))
        for _ in 0..<(changes * 2 + 8) {
            guard key("cmd+z", c) else { return nil }
            await pause(30)
            if let i = await everything(c), Set(i.map(\.id)) == want { break }
        }
        return nil
    }
    /// The colours of the user's pen and the lock of the tools, as they were before the work.
    private func giveBack(_ c: Canvas, painted: (ink: Bool, paper: Bool)) async {
        let ink = painted.ink || boardInk != nil, pen = boardPen ?? ("#1e1e1e", "transparent")
        if ink || painted.paper, key("r", c) {
            await pause(60)
            if ink { _ = await paint(BoardInk.name(pen.0), fill: false, c) }
            if painted.paper { _ = await paint(pen.1 == "transparent" || pen.1.isEmpty ? nil : BoardInk.name(pen.1), fill: true, c) }
            _ = key("v", c)
        }
        if boardLocked { _ = key("q", c) }
        boardLocked = false; boardInk = nil; boardPen = nil
    }
    private func halted(_ c: Canvas, _ why: String) -> ActionResult {
        let stop = Task.isCancelled
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == c.pid, !IsSecure.on { _ = Keyboard.press(KeyChord("escape")!) }
        if stop { return .stale("Stopped.") }
        guard alive(c) else { return .stale(L("Another app is in front now.")) }
        return .failed(why.isEmpty ? "The board did not react as expected. Look at the board lines and go on from there." : why)
    }

    /// Whether there is no need to ask: it asks only when the whole board would be erased.
    func ownsBoard(_ text: String) -> Bool {
        guard let b = boardSeen else { return false }
        return !BoardPlan(text, on: b).wipes(b)
    }

    // MARK: Undoing

    public func undoDrawing() async -> Bool? {
        guard let d = boardDrawn, (try? read()).map({ Risk.isBoard($0.state) }) == true, let c = await canvas(), c.place == d.after.place else { return nil }
        let t = Date(), clip = Keyboard.Clipboard("")
        defer { clip.restore(force: true) }
        await beforeKeys()
        guard let now = await everything(c) else { return nil }
        // The user has drawn something since then: only the last step is undone, as usual.
        guard now == d.after.items else { _ = key("escape", c); boardDrawn = nil; return nil }
        await point(Cue(text: L("Undoing")))
        func same(_ a: [BoardItem], _ b: [BoardItem]) -> Bool { Set(a.map(\.id)) == Set(b.map(\.id)) && a.allSatisfy { i in b.contains { $0.id == i.id && $0.text == i.text && $0.stroke == i.stroke && $0.fill == i.fill && abs($0.rect.minX - i.rect.minX) < 1 && abs($0.rect.minY - i.rect.minY) < 1 } } }
        if d.before.items.isEmpty {
            // The board was empty: it is enough to erase what was drawn here.
            guard key("cmd+a", c), key("delete", c) else { return false }
            await pause(30)
            guard let i = await everything(c), i.isEmpty else { return false }
            boardDrawn = nil; boardSeen = d.before; BoardLog.add("undone in \(Self.ms(t))")
            return true
        }
        // Selecting is also a step in the memory of the board, so first go back as many as were really done, and then one by one.
        var n = 0
        while n < d.steps { guard key("cmd+z", c) else { return false }; n += 1; await pause(10) }
        for _ in 0..<60 {
            await pause(25)
            guard let i = await everything(c) else { return false }
            if same(i, d.before.items) { _ = key("escape", c); boardDrawn = nil; boardSeen = d.before; BoardLog.add("undone in \(Self.ms(t)), steps \(n) (guessed \(d.steps))"); return true }
            // One takes back this check, the other a real step.
            for _ in 0..<2 { guard key("cmd+z", c) else { return false }; await pause(10) }
            n += 1
        }
        _ = key("escape", c)
        return false
    }
}
