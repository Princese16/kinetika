import AppKit
import ApplicationServices
import Carbon.HIToolbox
import KinetikaCore

/// Double and right clicks, dragging, selecting and formatting words, a picture into a letter.
extension AXScreen {
    // MARK: The mouse

    func mouse(_ p: Press, _ s: Aim, _ r: Reading) async -> ActionResult {
        if case .element(let id) = s, let ref = r.refs[id], seen[id] == nil {
            guard unchanged(ref) else { return .stale(L("The element has changed or disappeared.")) }
            // The app can do this itself: more exactly than with the mouse.
            let actions = AX.actions(ref.element)
            if p == .right, actions.contains(kAXShowMenuAction) {
                // While the menu is open, the app does not return an answer.
                AXUIElementSetMessagingTimeout(ref.element, 0.4)
                defer { AXUIElementSetMessagingTimeout(ref.element, 0) }
                switch AXUIElementPerformAction(ref.element, kAXShowMenuAction as CFString) { case .success, .cannotComplete: return .done; default: break }
            }
            if p == .double, ref.kind != .field, actions.contains("AXOpen") {
                switch AXUIElementPerformAction(ref.element, "AXOpen" as CFString) { case .success, .cannotComplete: return .done; default: break }
            }
        }
        guard let f = spot(s, r) else { return .failed(L("I can't find where to press.")) }
        let c = CGPoint(x: f.midX, y: f.midY)
        await stepAside(c)
        if let i = Bar.at(c) { return press(i, right: p == .right) }
        guard reaches(c, pid: r.pid) else { return .failed(L("Another window covers that place.")) }
        guard Hand.shared.click(c, pid: r.pid, signature: r.state.signature, count: p == .double ? 2 : 1, right: p == .right) else { return .failed(L("The press failed.")) }
        return .done
    }

    func drag(_ a: Aim, _ b: Aim, _ r: Reading) async -> ActionResult {
        for case .element(let id) in [a, b] where seen[id] == nil {
            guard let ref = r.refs[id], unchanged(ref) else { return .stale(L("The element has changed or disappeared.")) }
        }
        guard let f = grip(a, r), let t = spot(b, r) else { return .failed(L("I can't find where to drag.")) }
        return await drag(CGPoint(x: f.midX, y: f.midY), CGPoint(x: t.midX, y: t.midY), r, text: Action.drag(a, b).brief(on: r.state))
    }

    /// What to take hold of: a line of a list by its icon or name, because its empty place would only start a selection.
    private func grip(_ s: Aim, _ r: Reading) -> CGRect? {
        guard case .element(let id) = s, let ref = r.refs[id], ref.kind == .row, let row = AX.frame(ref.element) else { return spot(s, r) }
        var queue = [ref.element], n = 0
        while !queue.isEmpty, n < 40 {
            let e = queue.removeFirst(); n += 1
            if [kAXStaticTextRole, kAXTextFieldRole, kAXImageRole].contains(AX.string(e, kAXRoleAttribute) ?? ""), let f = AX.frame(e), f.width > 8, f.height > 8, row.intersects(f) {
                // The field of the name is wider than the word itself.
                return CGRect(x: f.minX, y: f.minY, width: min(f.width, 28), height: f.height)
            }
            queue += AX.elements(e, kAXChildrenAttribute)
        }
        return spot(s, r)
    }

    /// The green pointer travels together with the dragged thing.
    func drag(_ a: CGPoint, _ b: CGPoint, _ r: Reading, text: String) async -> ActionResult {
        await stepAside(a); await stepAside(b)
        guard let w = Self.window(r.pid), AX.frame(w) == r.window || !r.window.isReal else { return .stale(L("The window has moved.")) }
        guard reaches(a, pid: r.pid), reaches(b, pid: r.pid) else { return .failed(L("Another window covers that place, or it is outside this app.")) }
        let pid = r.pid
        async let fly: Void = point(Cue(text: text, at: b))
        let end = await Hand.shared.drag(from: a, to: b) { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid && !IsSecureEventInputEnabled() }
        await fly
        switch end {
        case .done: return .done
        case .stopped: return .stale("Stopped.")
        case .busy: return .failed(L("You are moving the mouse right now, so I did not drag."))
        case .failed: return .failed(L("Dragging failed."))
        }
    }

    func slide(_ id: Int, _ percent: Double, _ r: Reading) async -> ActionResult {
        guard let ref = r.refs[id], unchanged(ref) else { return .stale(L("The element has changed or disappeared.")) }
        func number(_ a: String) -> Double? { (AX.raw(ref.element, a) as? NSNumber)?.doubleValue }
        let low = number(kAXMinValueAttribute), high = number(kAXMaxValueAttribute)
        if let low, let high, high > low {
            let want = low + (high - low) * percent / 100
            func there() async -> Bool {
                for _ in 0..<5 {
                    if let v = number(kAXValueAttribute), abs(v - want) <= max((high - low) * 0.03, high - low >= 4 ? 0.51 : 0) { return true }
                    try? await Task.sleep(for: .milliseconds(60))
                }
                return false
            }
            if await there() { return .done }
            if AX.isSettable(ref.element, kAXValueAttribute), AXUIElementSetAttributeValue(ref.element, kAXValueAttribute as CFString, NSNumber(value: want)) == .success, await there() { return .done }
        }
        // Like a person: takes the handle and pulls it.
        guard let f = AX.frame(ref.element), f.width > 4, f.height > 4 else { return .failed(L("I can't find the slider.")) }
        let upright = f.height > f.width * 1.5
        func at(_ k: Double) -> CGPoint {
            let pad = min(f.width, f.height) / 2, k = min(1, max(0, k))
            return upright ? CGPoint(x: f.midX, y: f.maxY - pad - (f.height - 2 * pad) * k) : CGPoint(x: f.minX + pad + (f.width - 2 * pad) * k, y: f.midY)
        }
        let knob = AX.elements(ref.element, kAXChildrenAttribute).first { AX.string($0, kAXRoleAttribute) == kAXValueIndicatorRole }.flatMap(AX.frame).map { CGPoint(x: $0.midX, y: $0.midY) }
        let from: CGPoint
        if let knob { from = knob } else if let v = number(kAXValueAttribute), let low, let high, high > low { from = at((v - low) / (high - low)) } else { return .failed("The slider does not tell its position. Send look=true and drag its knob by its place in the picture.") }
        return await drag(from, at(percent / 100), r, text: Action.slide(id, percent).brief(on: r.state))
    }

    // MARK: Selecting and formatting words

    func select(_ id: Int?, _ p: Passage, _ styles: [KinetikaCore.Style], _ r: Reading) async -> ActionResult {
        let root = AXUIElementCreateApplication(r.pid)
        if let id {
            guard let ref = r.refs[id] else { return .stale(L("The field is gone.")) }
            guard unchanged(ref) else { return .stale(L("The field has changed or disappeared.")) }
            if ref.kind != .field { return styles.isEmpty ? await sweep(p, id, r) : .failed("This is not a text field, so its text cannot be formatted.") }
            await beforeKeys()
            if case let c = await click(ref, pid: r.pid), c != .done { return c }
            try? await Task.sleep(for: .milliseconds(80))
        } else { await beforeKeys() }
        guard !IsSecureEventInputEnabled(), let focus = AX.element(root, kAXFocusedUIElementAttribute), let node = Node(focus), !node.secure else {
            return id == nil && styles.isEmpty && !IsSecureEventInputEnabled() ? await sweep(p, nil, r) : .failed(L("No field is selected."))
        }
        // The whole page is selected and not a field: its text is selected with the mouse.
        if id == nil, styles.isEmpty, node.kind != .field { return await sweep(p, nil, r) }
        if let id, let ref = r.refs[id], !Self.related(ref.element, focus) { return .failed("The cursor did not get into that field, so nothing was changed.") }
        let text = Self.written(focus) ?? "", places = p.places(in: text)
        if places.isEmpty {
            if id == nil, styles.isEmpty { return await sweep(p, nil, r) }
            return .failed("These exact words are not in the field. Copy them from the list character for character.")
        }
        if p.nth == nil, places.count > 1 { return .failed("These words are there \(places.count) times. Add which one: |1 to |\(places.count).") }
        guard (p.nth ?? 1) <= places.count else { return .failed("These words are there only \(places.count) times.") }
        let place = places[(p.nth ?? 1) - 1], t = text as NSString
        if let b = AX.bounds(focus, place), b.width > 1, b.height > 4, r.window.intersects(b) { await point(Cue(text: Action.select(id, p.words, styles).brief(on: r.state), at: CGPoint(x: b.minX + 2, y: b.maxY - 2))) }
        let mine: () -> Bool = { NSWorkspace.shared.frontmostApplication?.processIdentifier == r.pid && !IsSecureEventInputEnabled() }
        guard !Task.isCancelled, mine() else { return .stale(L("Another app is in front now.")) }
        if p.all { if let bad = await selectAll(focus, node: node) { return bad } } else {
            let h = Hunk(at: place.location, old: t.substring(with: place), new: "", after: t.substring(from: place.location + place.length).count, lead: "")
            guard await select(h, in: focus, node: node).ok else { return .failed(L("I could not select these words, so I changed nothing.")) }
        }
        guard !styles.isEmpty else { return .done }
        var blind = false
        for s in styles {
            guard !Task.isCancelled, mine() else { return .stale("Stopped.") }
            // What is already bold is not pressed a second time: the key would remove it.
            if Self.has(s, focus, place) == true { continue }
            guard Keyboard.press(KeyChord(s.chord)!) else { return .failed(L("I don't know this key.")) }
            var now: Bool?
            for _ in 0..<8 {
                try? await Task.sleep(for: .milliseconds(60))
                now = Self.has(s, focus, place)
                if now != false { break }
            }
            if now == false { return .failed("The text did not become \(s.rawValue). This field may keep only plain text, or the app has its own button for it.") }
            if now == nil { blind = true }
        }
        // The selection is removed: otherwise the next letter would replace all the words.
        if mine() { _ = Keyboard.press(KeyChord("right")!) }
        // The app does not tell the look, but the text must stay the same.
        if blind, let now = Self.written(focus), Self.plain(now) != Self.plain(text) { return .failed("The words in the field changed instead of their look. ⌘Z undoes it.") }
        return .done
    }

    /// Is this whole place of the text already like that? nil: the app does not say.
    static func has(_ s: KinetikaCore.Style, _ e: AXUIElement, _ at: NSRange) -> Bool? {
        var range = CFRange(location: at.location, length: at.length), out: CFTypeRef?
        guard let v = AXValueCreate(.cfRange, &range), AXUIElementCopyParameterizedAttributeValue(e, kAXAttributedStringForRangeParameterizedAttribute as CFString, v, &out) == .success,
              let a = out as? NSAttributedString, a.length > 0 else { return nil }
        var all = true, known = false
        a.enumerateAttributes(in: NSRange(location: 0, length: a.length)) { d, r, _ in
            guard !a.attributedSubstring(from: r).string.allSatisfy(\.isWhitespace) else { return }
            let font = d[.init("AXFont")] as? [String: Any]
            if font != nil { known = true }
            let name = (font?["AXFontName"] as? String ?? "").lowercased()
            switch s {
            case .bold: all = all && (font?["AXFontBold"] as? Bool == true || ["bold", "heavy", "black"].contains { name.contains($0) })
            case .italic: all = all && (font?["AXFontItalic"] as? Bool == true || ["italic", "oblique"].contains { name.contains($0) })
            case .underline: all = all && ((d[.init("AXUnderline")] as? NSNumber)?.intValue ?? 0) > 0
            }
        }
        return known ? all : nil
    }

    /// Selects the text of a page or a document that cannot be changed: drags the mouse over it.
    private func sweep(_ p: Passage, _ id: Int?, _ r: Reading) async -> ActionResult {
        guard !p.all else { return .failed("Name the exact words to select; for everything press cmd+a.") }
        guard let w = Self.window(r.pid) else { return .failed(L("I can't find the window.")) }
        let rects: [CGRect]
        if let a = words(p.words, id: id, r, w, skip: (p.nth ?? 1) - 1), case .at(let l) = a.check() { rects = l } else if let l = await read(p.words, r) { rects = l } else { return .failed("These words were not found on the visible screen.") }
        guard let a = rects.first, let b = rects.last else { return .failed("These words were not found on the visible screen.") }
        return await drag(CGPoint(x: a.minX + 1, y: a.midY), CGPoint(x: b.maxX - 0.5, y: b.midY), r, text: Action.select(nil, p.words).brief(on: r.state))
    }

    // MARK: A picture into a letter

    func attach(_ id: Int?, _ r: Reading) async -> ActionResult {
        guard let photo, Date().timeIntervalSince(photo.when) < 1800 else { return .failed("There is no fresh screenshot yet. Take one first with screenshot.") }
        await beforeKeys()
        if let id {
            guard let ref = r.refs[id], unchanged(ref) else { return .stale(L("The field has changed or disappeared.")) }
            guard ref.kind == .field else { return .failed("This is not a text field. Give the field where the text of the letter or message goes.") }
            if case let c = await click(ref, pid: r.pid), c != .done { return c }
            try? await Task.sleep(for: .milliseconds(80))
            // The picture is put after what is already written.
            if let f = AX.element(AXUIElementCreateApplication(r.pid), kAXFocusedUIElementAttribute), let n = Node(f), n.role != kAXTextFieldRole, !Self.plain(Self.written(f) ?? "").isEmpty { _ = Keyboard.press(KeyChord("cmd+down")!); try? await Task.sleep(for: .milliseconds(50)) }
        }
        guard let focus = AX.element(AXUIElementCreateApplication(r.pid), kAXFocusedUIElementAttribute), let node = Node(focus), !node.secure, !IsSecureEventInputEnabled() else { return .failed(L("No field is selected.")) }
        guard node.kind == .field || node.role == "AXWebArea" || AX.isSettable(focus, kAXSelectedTextRangeAttribute) else { return .failed(L("No text field is selected.")) }
        guard !Task.isCancelled, NSWorkspace.shared.frontmostApplication?.processIdentifier == r.pid else { return .stale(L("Another app is in front now.")) }
        let c = Keyboard.Clipboard(png: photo.png)
        defer { c.restore() }
        guard Keyboard.press(KeyChord("cmd+v")!) else { return .failed(L("Pasting failed.")) }
        // Pages do not take a bigger picture at once.
        try? await Task.sleep(for: .milliseconds(900))
        return .done
    }
}
