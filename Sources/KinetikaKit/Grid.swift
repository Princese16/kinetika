import AppKit
import ApplicationServices
import Carbon.HIToolbox
import KinetikaCore

/// A spreadsheet in a browser. The cells are drawn as a picture, so they are reached through the address field (the Name Box) and the clipboard.
struct Board {
    var pid: pid_t, box: AXUIElement, grid: AXUIElement?, place: String, frame: CGRect
}

/// How long each step takes: this shows what can still be made faster. The content of cells is not written here.
public enum SheetLog {
    public static func add(_ s: String) {
        let d = UserDefaults.standard, t = Date().formatted(.iso8601.time(includingFractionalSeconds: false))
        d.set(Array(((d.stringArray(forKey: "sheetLog") ?? []) + ["\(t) \(s)"]).suffix(60)), forKey: "sheetLog")
    }
}

extension AXScreen {
    /// This is how long to wait at most until a new table opens.
    static let sheetPatience = 18.0
    /// This many cells are written one by one; a bigger table is put in by groups of rows.
    static let typedCells = 40

    static func isNameBox(_ e: ScreenElement) -> Bool {
        guard e.kind == .field else { return false }
        let n = Text.fold(e.label).filter { $0.isLetter || $0 == " " }
        return n.contains("name box")
    }

    private static func isSheetTab(_ n: String) -> Bool { let t = Text.fold(n); return t.hasPrefix("worksheet") }
    private static func isGrid(_ e: ScreenElement) -> Bool { let t = Text.fold(e.label); return e.kind == .field && t.hasPrefix("grid") }
    /// Which file and which of its sheets.
    static func place(_ s: ScreenState) -> String {
        let c = URLComponents(string: s.url), id = (c?.queryItems ?? []).filter { ["id"].contains($0.name.lowercased()) }.compactMap(\.value).joined()
        let tab = s.elements.first { [.radio, .tab].contains($0.kind) && ($0.value == "1") && isSheetTab($0.name) }?.name ?? ""
        return (c?.host ?? s.bundleID) + "|" + (id.isEmpty ? c?.path ?? s.windowTitle : id) + "|" + tab
    }

    /// The open table; if it is still loading, wait.
    func board(within s: Double = 0) async -> Board? {
        let t = Date()
        repeat {
            if let r = try? read(), Risk.isOffice(r.state), let e = r.state.elements.first(where: Self.isNameBox), let ref = r.refs[e.id], !e.value.isEmpty {
                let g = r.state.elements.first { $0.id != e.id && Self.isGrid($0) }
                return Board(pid: r.pid, box: ref.element, grid: g.flatMap { r.refs[$0.id]?.element }, place: Self.place(r.state), frame: r.window)
            }
            if Task.isCancelled || s == 0 { return nil }
            try? await Task.sleep(for: .milliseconds(120))
        } while Date().timeIntervalSince(t) < s
        return nil
    }

    private func alive(_ b: Board) -> Bool { !Task.isCancelled && NSWorkspace.shared.frontmostApplication?.processIdentifier == b.pid && !IsSecure.on }
    private func focused(_ b: Board) -> AXUIElement? { AX.element(AXUIElementCreateApplication(b.pid), kAXFocusedUIElementAttribute) }
    private func inBox(_ b: Board) -> Bool { focused(b).map { Self.related($0, b.box) } ?? false }
    /// Which cell is active.
    private func here(_ b: Board) -> Area? { AX.string(b.box, kAXValueAttribute).flatMap(Area.init) }
    private func until(_ ms: Int, _ ok: () -> Bool) async -> Bool {
        for _ in 0...(ms / 10) { if ok() { return true }; if Task.isCancelled { return false }; try? await Task.sleep(for: .milliseconds(10)) }
        return false
    }

    /// Goes to a cell or selects a range and makes sure that the keyboard belongs to the cells again and not to the address.
    func go(_ address: String, _ b: Board) async -> Bool {
        guard let want = Area(address) else { return false }
        for _ in 0..<2 {
            guard alive(b) else { return false }
            AXUIElementSetAttributeValue(b.box, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            guard await until(250, { inBox(b) }) else { continue }
            guard alive(b), Keyboard.press(KeyChord("cmd+a")!), await Keyboard.type(address), Keyboard.press(KeyChord("return")!) else { return false }
            var left = await until(120) { !inBox(b) }
            // Sometimes the cell gets selected but the cursor stays in the address field: then the typed text would go to the wrong place.
            if !left, let g = b.grid { AXUIElementSetAttributeValue(g, kAXFocusedAttribute as CFString, kCFBooleanTrue); left = await until(200) { !inBox(b) } }
            if !left, alive(b) { _ = Keyboard.press(KeyChord("escape")!); left = await until(200) { !inBox(b) } }
            if left, await until(500, { here(b).map { $0.c0 == want.c0 && $0.r0 == want.r0 } ?? false }) { return true }
        }
        return false
    }

    /// Copies what is selected. `several`: wait for several cells and not for the app's request to wait.
    private func grab(_ b: Board, several: Bool) async -> [[String]]? {
        let mark = "kinetika-" + UUID().uuidString, c = Keyboard.Clipboard(mark)
        defer { c.restore(force: true) }
        for _ in 0..<12 {
            guard alive(b), !inBox(b), Keyboard.press(KeyChord("cmd+c")!) else { return nil }
            var got: String?
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(20))
                if Task.isCancelled { return nil }
                if let s = NSPasteboard.general.string(forType: .string), s != mark { got = s; break }
                if NSPasteboard.general.string(forType: .string) == nil { got = ""; break }
            }
            guard alive(b) else { return nil }
            _ = Keyboard.press(KeyChord("escape")!)
            if let got, !several || got.contains(where: { $0 == "\t" || $0.isNewline }) { return Cells.grid(got) }
            // For a bigger range the app first fetches it from the server.
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(mark, forType: .string)
            try? await Task.sleep(for: .milliseconds(160))
        }
        return nil
    }

    public func sheet(fresh: Bool) async -> SheetRead? {
        guard let r = current, Risk.isOffice(r.state), !r.state.elements.contains(where: \.inDialog) else { return nil }
        guard let b = await board() else { return nil }
        if let k = known, k.place == b.place, !stale, !fresh, Date().timeIntervalSince(readAt) < 30 { return k }
        if Front.isOwn, !(await Front.giveBack(to: b.pid)) { return nil }
        let t = Date()
        await beforeKeys()
        let active = here(b)
        if inBox(b), let a = active { guard await go(a.text, b) else { return nil } }
        // What the user selected: from the active cell as much as was copied.
        var chosen = active
        if let a = active, let g = await grab(b, several: false) { let z = Cells.size(g); chosen = Area(a.c0, a.r0, min(Area.columns, a.c0 + z.columns - 1), min(Area.rows, a.r0 + z.rows - 1)) }
        guard await go("A1:Z200", b), var g = await grab(b, several: true) else { SheetLog.add("reading failed"); if let a = active { _ = await go(a.text, b) }; return nil }
        var whole = g.count < 200 && !g.contains { $0.count >= 26 && !$0[25].isEmpty }
        if !whole, await go("A1:AZ1500", b), let more = await grab(b, several: true), more.count >= g.count {
            g = more
            whole = g.count < 1500 && !g.contains { $0.count >= 52 && !$0[51].isEmpty }
        }
        if let c = chosen { _ = await go(c.text, b) }
        let s = SheetRead(place: b.place, cells: g, chosen: chosen, whole: whole)
        known = s; stale = false; readAt = Date()
        SheetLog.add("read \(s.cells.count) rows in \(Self.ms(t))")
        return s
    }
    static func ms(_ t: Date) -> String { "\(Int(Date().timeIntervalSince(t) * 1000)) ms" }

    public func sheetNote() async -> String? { defer { note = nil }; return note }

    // MARK: Writing

    /// `replaces`: it may write over what the model has already seen (a correction) and not only into an empty place.
    func put(_ g0: [[String]], at address: String?, replaces: Bool, look: TableLook? = nil) async -> ActionResult {
        let t = Date(), fresh = known == nil
        guard let b = await board(within: Self.sheetPatience) else { return Task.isCancelled ? .stale("Stopped.") : .failed("No open spreadsheet was found here. Open the workbook first and wait until its grid is visible.") }
        await beforeKeys()
        // What separates the parts of a formula depends on the language of the table: remember what worked.
        let d = UserDefaults.standard, key = "sheetSemicolon", semi = d.object(forKey: key) as? Bool ?? known?.decimalComma
        var g = semi.map { s in g0.map { $0.map { Cells.separated($0, semicolon: s) } } } ?? g0
        guard let start = address.flatMap(Area.init) ?? here(b) else { return .failed("The address of the first cell is not valid.") }
        let z = Cells.size(g), a = Area(start.c0, start.r0, start.c0 + z.columns - 1, start.r0 + z.rows - 1)
        // On another sheet: the sheet in front is not the one that was read.
        let sheetName = address.flatMap { $0.contains("!") ? String($0[..<$0.lastIndex(of: "!")!]) + "!" : nil } ?? ""
        let seen = sheetName.isEmpty && known?.place == b.place ? known : nil
        // The pointer flies there while we go to the place.
        async let flight: Void = point(Cue(text: L("Filling in"), at: Self.guess(a, b), writes: true))
        // Only in its own new file that was just opened is the empty place not checked.
        if seen == nil && !newBook || !replaces {
            var there = seen
            if there == nil, await go(sheetName + a.text, b), let c = await grab(b, several: !a.isOne) { there = SheetRead(place: b.place, cells: []); there!.put(c, at: a) }
            if let there, !there.filled(a).isEmpty, !OwnCells.shared.covers(a, there), warned != b.place + a.text {
                warned = b.place + a.text
                _ = await flight
                return .failed("These cells already hold data (\(PlannerWire.said(there.filled(a).prefix(12).map { "\(Area.name($0.c, $0.r)) \(there.value($0.c, $0.r))" }.joined(separator: ", ")))), so nothing was written. If the user wants them replaced, send it again; otherwise use an empty place\(there.whole && seen != nil ? ", for example A\((there.used?.r1 ?? 0) + 2)" : "").")
            }
        }
        _ = await flight
        guard await go(sheetName + start.first, b) else { return failure(b, "The first cell could not be reached.") }
        let many = z.rows * z.columns, simple = !g.contains { $0.contains { $0.contains(where: { $0.isNewline || $0 == "\t" }) || $0.hasPrefix("\"") || $0.count > 200 } }
        var how = "one by one", ok = false
        if many <= Self.typedCells, simple { ok = await typeCells(g, a, b) }
        if !ok {
            guard alive(b) else { return failure(b, "") }
            how = ok ? how : "in groups"
            ok = await pasteRows(g, a, b, sheetName, look: look)
        } else if let look, !holes(g, a, b), await go(sheetName + start.first, b) {
            // The same cells once more, only with their looks: one paste instead of ten buttons.
            how += " with looks"
            _ = await drop(g, b, html: look.html(g, from: 0, of: g))
        }
        guard alive(b) else { return failure(b, "") }
        // Check: read what those cells have now.
        var check = Cells.Check(), got: [[String]] = []
        for round in 0..<3 {
            guard await go(sheetName + a.text, b), let now = await grab(b, several: !a.isOne) else { continue }
            got = now
            check = Cells.check(g, got, at: a)
            let off = Set(check.wrong + check.bad.compactMap { $0.split(separator: " ").first.map(String.init) })
            if !off.isEmpty, round == 0 {
                // Formulas with several parts were not accepted: write the same with another separator without asking the model.
                let other = g.enumerated().map { i, r in r.enumerated().map { j, v -> String in
                    guard off.contains(Area.name(a.c0 + j, a.r0 + i)) else { return v }
                    let s = Cells.separated(v, semicolon: true)
                    return s == v ? Cells.separated(v, semicolon: false) : s
                } }
                if other != g {
                    how += ", other separator"
                    let semicolon = other.joined().contains { Cells.isFormula($0) && $0.contains(";") }
                    g = other
                    _ = Keyboard.press(KeyChord("escape")!)
                    if await pasteRows(g, a, b, sheetName), await go(sheetName + a.text, b), let again = await grab(b, several: !a.isOne) {
                        got = again; check = Cells.check(g, got, at: a)
                        if check.wrong.isEmpty, check.bad.isEmpty { d.set(semicolon, forKey: key) }
                    }
                }
            }
            if check.wrong.isEmpty { break }
            // If formulas became text or something was not written, put it in again plainly: the looks stay.
            if round == 1 { how += ", corrected"; _ = await pasteRows(g, a, b, sheetName) } else { try? await Task.sleep(for: .milliseconds(250)) }
        }
        stale = true; newBook = false; written = Cells.text(g)
        SheetLog.add("wrote \(many) cells \(how) in \(Self.ms(t))\(fresh ? ", not read yet" : ""), \(check.wrong.count) differ, errors \(check.bad.count)")
        guard alive(b) else { return failure(b, "") }
        if look != nil, check.wrong.count <= max(0, many / 5), !got.isEmpty { await widths(a, b, sheetName) }
        guard alive(b) else { return failure(b, "") }
        if got.isEmpty { return .failed("It is not clear whether the cells were written: they could not be read back. Look at the cells lines before doing it again.") }
        OwnCells.shared.wrote(got.enumerated().map { i, r in r.enumerated().map { j, v in i < g.count && j < g[i].count && !g[i][j].isEmpty ? (Cells.isFormula(g[i][j]) ? OwnCells.counted : v) : "" } }, at: a, in: b.place)
        if !check.bad.isEmpty { return .failed("Written, but these formulas show an error: \(check.bad.prefix(8).joined(separator: ", ")). Correct only these cells (perhaps ; instead of , between arguments, or a text where a number is needed).") }
        if check.wrong.count > max(0, many / 5) { return .failed("These cells do not hold what was sent: \(check.wrong.prefix(12).joined(separator: ", ")). Look at the cells lines and write only what is missing.") }
        if !check.results.isEmpty { note = "The formulas now show: " + PlannerWire.said(check.results.prefix(20).joined(separator: ", ")) }
        return .done
    }

    private func failure(_ b: Board, _ m: String) -> ActionResult {
        stale = true
        if Task.isCancelled { return .stale("Stopped.") }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != b.pid { return .stale(L("Another app is in front now.")) }
        SheetLog.add("failed: \(m)")
        return .failed(m)
    }

    /// Cell by cell like a person, only fast. false: the app does not go where expected; then paste.
    private func typeCells(_ g: [[String]], _ a: Area, _ b: Board) async -> Bool {
        for (i, row) in g.enumerated() {
            let last = row.lastIndex { !$0.isEmpty } ?? 0
            for (j, v) in row.enumerated().prefix(last + 1) {
                guard alive(b), !inBox(b) else { return false }
                if !v.isEmpty {
                    guard await Keyboard.type(v) else { return false }
                    // The app itself suggests the text of a similar cell: its end is erased.
                    if !Cells.isFormula(v), v.contains(where: \.isLetter) { _ = Keyboard.press(KeyChord("forwarddelete")!) }
                }
                if j < last { _ = Keyboard.press(KeyChord("tab")!) }
            }
            _ = Keyboard.press(KeyChord("return")!)
            if i < g.count - 1 || i == 0 {
                let next = (a.c0, a.r0 + i + 1)
                // The first row is checked carefully, the others only so as not to fall behind.
                guard await until(i == 0 ? 700 : 400, { here(b).map { $0.c0 == next.0 && $0.r0 == next.1 } ?? false }) else { _ = Keyboard.press(KeyChord("escape")!); return false }
            }
        }
        return true
    }

    /// Whether there is already something where we write nothing.
    private func holes(_ g: [[String]], _ a: Area, _ b: Board) -> Bool {
        known.map { k in k.place == b.place && k.filled(a).contains { p in let r = p.r - a.r0, c = p.c - a.c0; return r < g.count && (c >= g[r].count || g[r][c].isEmpty) } } ?? false
    }

    /// By groups of rows: the table fills before your eyes, but quickly.
    private func pasteRows(_ g: [[String]], _ a: Area, _ b: Board, _ sheet: String, look: TableLook? = nil) async -> Bool {
        let step = max(4, Int((Double(g.count) / 6).rounded(.up)))
        // An empty cell means "do not change", and pasting would delete what was there.
        if holes(g, a, b) {
            for (i, row) in g.enumerated() {
                var j = 0
                while j < row.count {
                    guard !row[j].isEmpty else { j += 1; continue }
                    var k = j; while k < row.count, !row[k].isEmpty { k += 1 }
                    guard await go(sheet + Area.name(a.c0 + j, a.r0 + i), b), await drop([Array(row[j..<k])], b) else { return false }
                    j = k
                }
            }
            return true
        }
        var i = 0
        while i < g.count {
            let part = Array(g[i..<min(g.count, i + step)])
            guard await go(sheet + Area.name(a.c0, a.r0 + i), b), await drop(part, b, html: look?.html(part, from: i, of: g)) else { return false }
            i += step
        }
        return true
    }
    private func drop(_ g: [[String]], _ b: Board, html: String? = nil) async -> Bool {
        guard alive(b), !inBox(b) else { return false }
        let c = html.map { Keyboard.Clipboard(Cells.text(g), html: $0) } ?? Keyboard.Clipboard(Cells.text(g))
        guard Keyboard.press(KeyChord("cmd+v")!) else { c.restore(); return false }
        try? await Task.sleep(for: .milliseconds(180))
        c.restore()
        return !Task.isCancelled
    }

    /// The width of the columns by their content: through the Format menu of the app. If it fails the table is still tidy, only the columns are narrower.
    private func widths(_ a: Area, _ b: Board, _ sheet: String) async {
        let t = Date()
        func press(_ r: Reading?, _ ok: (ScreenElement) -> Bool) -> Bool {
            guard let r, let e = r.state.elements.first(where: { $0.enabled && ok($0) }), let ref = r.refs[e.id] else { return false }
            return [.success, .cannotComplete].contains(AXUIElementPerformAction(ref.element, kAXPressAction as CFString))
        }
        guard await go(sheet + "\(Area.letters(a.c0)):\(Area.letters(a.c1))", b), alive(b) else { return }
        guard press(try? read(), { [.menu, .button].contains($0.kind) && ["format"].contains(Text.fold($0.name)) }) else { SheetLog.add("width: menu not found"); _ = await go(sheet + a.first, b); return }
        var done = false
        for _ in 0..<15 where !done {
            try? await Task.sleep(for: .milliseconds(60))
            guard alive(b) else { return }
            done = press(try? read()) { let n = Text.fold($0.name); return (n.contains("autofit")) && (n.contains("column")) }
        }
        if !done { _ = Keyboard.press(KeyChord("escape")!) } else { try? await Task.sleep(for: .milliseconds(120)) }
        _ = await go(sheet + a.first, b)
        SheetLog.add("width \(done ? "fitted" : "not fitted") in \(Self.ms(t))")
    }

    // MARK: Ranges

    func select(_ address: String, clear: Bool, fit: Bool = false) async -> ActionResult {
        guard let b = await board(within: Self.sheetPatience), let a = Area(address) else { return .failed("No open spreadsheet was found here.") }
        await beforeKeys()
        if fit { await widths(a, b, address.contains("!") ? String(address[..<address.lastIndex(of: "!")!]) + "!" : ""); return alive(b) ? .done : failure(b, "") }
        await point(Cue(text: clear ? L("Clearing") : L("Selecting"), at: Self.guess(a, b)))
        guard await go(address, b) else { return failure(b, "The cells could not be selected.") }
        picked = a
        guard clear else { return .done }
        guard alive(b), Keyboard.press(KeyChord("delete")!) else { return failure(b, "") }
        try? await Task.sleep(for: .milliseconds(150))
        stale = true
        OwnCells.shared.forget(a, in: b.place)
        return .done
    }

    /// After other actions (sorting, deleting rows) the sheet has to be read again.
    func touched(_ action: Action, on s: ScreenState) {
        if case .openURL(let u) = action { newBook = u.lowercased().contains("excel.new") || u.lowercased().contains("sheets.new"); known = nil; return }
        guard !action.isCells, !action.isOverlay else { return }
        switch action {
        case .wait, .scroll, .find, .fit: return
        default: stale = true
        }
        if let w = action.wipes(on: s), let p = picked, w.rows || w.columns { OwnCells.shared.cut(p, rows: w.rows, in: Self.place(s)) }
    }

    public func ownsWhat(_ action: Action, on state: ScreenState) async -> Bool {
        if case .board(let t) = action { return ownsBoard(t) }
        guard let w = action.wipes(on: state) else { return false }
        var area = picked
        if case .range(let t, _, _) = action { if t.contains("!") { return false }; area = Area(t) }
        guard var a = area, let b = await board() else { return false }
        // Exactly what Kinetika itself chose must be selected.
        if case .range = action {} else { guard here(b).map({ $0.c0 == a.c0 && $0.r0 == a.r0 }) ?? false else { return false } }
        if w.rows { a = Area(1, a.r0, Area.columns, a.r1) }
        if w.columns { a = Area(a.c0, 1, a.c1, Area.rows) }
        guard let s = await sheet(fresh: Date().timeIntervalSince(readAt) > 5) else { return false }
        if case .range = action {} else { _ = await go(picked!.text, b) }
        return OwnCells.shared.covers(a, s)
    }

    /// The approximate place of a cell on the screen: for the pointer, not for clicking.
    private static func guess(_ a: Area, _ b: Board) -> CGPoint? {
        guard let g = b.grid.flatMap(AX.frame), b.frame.isReal else { return nil }
        let x = g.minX + 42 + Double(a.c0 - 1) * 64 + 32, y = g.minY + 20 + Double(a.r0 - 1) * 20 + 10
        return CGPoint(x: min(x, b.frame.maxX - 60), y: min(y, b.frame.maxY - 80))
    }
}

enum IsSecure { static var on: Bool { IsSecureEventInputEnabled() } }
