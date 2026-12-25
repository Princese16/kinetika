import AppKit
import ApplicationServices
import KinetikaCore

/// A search in the whole page or list, not only in the visible part of the window.
extension AXScreen {
    /// For checks: what was pressed while reading and why it stopped.
    nonisolated(unsafe) public static var trace: ((String) -> Void)?
    /// The part of the window to scroll: the one that has the given element, or the whole window.
    func area(_ near: Int?, _ r: Reading) -> CGRect {
        if let near, let ref = r.refs[near] {
            if ref.kind == .part { return ref.frame }
            if let p = r.state.element(near)?.part, let own = r.refs[p] { return own.frame }
            if let v = part(of: ref.element, r) {
                // On a page or in an app like Discord a side list does not report an area of its own: scroll in its column.
                guard r.state.element(near)?.inPage == true, ref.frame.width > 1, ref.frame.width < v.width * 0.4 else { return v }
                let c = CGRect(x: ref.frame.minX, y: v.minY, width: ref.frame.width, height: v.height).intersection(v)
                return c.isNull ? v : c
            }
        }
        return biggest(r) ?? r.window
    }

    /// The visible place of the scrolling part that has the element.
    private func part(of e: AXUIElement, _ r: Reading) -> CGRect? {
        guard let s = Anchor.scroller(e), let f = AX.frame(s) else { return nil }
        let v = f.intersection(r.window)
        return v.isNull || v.width < 20 || v.height < 20 ? nil : v
    }

    /// The biggest scrolling part of the window: something completely different may be in the middle of the window.
    private func biggest(_ r: Reading) -> CGRect? {
        guard r.window.isReal, let w = Self.window(r.pid) else { return nil }
        var best: CGRect?, queue = [w], seen = 0
        let begun = Date()
        while !queue.isEmpty, seen < 600, Date().timeIntervalSince(begun) < 0.3 {
            let e = queue.removeFirst()
            seen += 1
            if AX.string(e, kAXRoleAttribute) == kAXScrollAreaRole, let f = AX.frame(e) {
                let v = f.intersection(r.window)
                if !v.isNull, v.width > 60, v.height > 40, v.width * v.height > (best.map { $0.width * $0.height } ?? 0) { best = v }
                continue
            }
            queue += AX.elements(e, kAXChildrenAttribute)
        }
        return best
    }

    /// The text above and below the visible part, in the order it has on the page.
    public func beyond() async -> [String] {
        guard let r = current, r.window.isReal, let w = Self.window(r.pid) else { return [] }
        var out: [String] = [], size = 0
        var far = Far(window: r.window, limit: 0.5)
        far.each(w) { n, name in
            guard let f = n.frame, !f.intersects(r.window) else { return true }
            let side = f.minY >= r.window.maxY ? "below" : f.maxY <= r.window.minY ? "above" : ""
            guard !side.isEmpty, name.count > 1, out.last != side + name else { return true }
            out.append(side + name)
            size += min(name.count, 600)
            return size < 14_000
        }
        return out
    }

    /// Reads a page the way a person does: screen by screen, opening what is hidden under "Read more" or "Specifications",
    /// and stopping where other offers begin. Returns the text of the whole page.
    /// nil: this is not a browser page.
    public func readThrough() async -> [String]? {
        guard let r = current, var web = r.web, r.window.isReal, let w = Self.window(r.pid) else { return nil }
        if Front.isOwn, !(await Front.giveBack(to: r.pid)) { return nil }
        let area = area(nil, r), begun = Date()
        func front() -> Bool { !Task.isCancelled && NSWorkspace.shared.frontmostApplication?.processIdentifier == r.pid }
        /// The same page although a "#part" may change at the end of the address.
        func page(_ u: String) -> String { String(u.split(separator: "#", omittingEmptySubsequences: false).first ?? "") }
        let home = page(r.state.url)
        var lines: [String] = [], known: Set<String> = [], ends = false
        /// The whole text of the page in order.
        func whole(_ limit: Double) -> [String] {
            var out: [String] = [], far = Far(window: r.window, limit: limit)
            // Only the page itself: the names of other tabs do not belong to it.
            far.each(web) { n, name in
                // Short links and buttons are the menu of the site; the model does not need them again.
                guard n.kind == .text || name.count >= 30 || n.kind == .row, name.count > 1 else { return true }
                out.append(name)
                return out.count < 4_000
            }
            return out
        }
        func collect(_ limit: Double) {
            let all = whole(limit), cut = Reader.end(all) ?? all.count
            if cut < all.count { ends = true }
            for l in all[..<cut] where known.insert(l).inserted || (l.count < 24 && lines.last != l) { lines.append(l) }
        }
        var pressed: [AXUIElement] = [], same: [String: Int] = [:]
        /// Presses the visible buttons that hide text of this page.
        func reveal(_ now: Reading) async -> Bool {
            for e in now.state.elements where pressed.count < 10 && e.inPage && e.enabled && !e.inDialog && [.button, .link, .tab, .radio, .other, .menu].contains(e.kind) {
                guard let ref = now.refs[e.id], !e.name.isEmpty else { continue }
                let f = ref.frame
                guard f.width > 1, f.midY > area.minY + 8, f.midY < area.maxY - 8, f.midX > area.minX, f.midX < area.maxX else { continue }
                // A closed section ("Specifications") or a tab inside the page that is not open.
                // Safari calls the tabs of a page choices; real choices (a size, a colour) are not in a group of tabs.
                let tab = e.kind == .tab || (e.kind == .radio && AX.element(ref.element, kAXParentAttribute).flatMap { AX.string($0, kAXRoleAttribute) } == kAXTabGroupRole)
                guard e.kind != .radio || tab else { continue }
                let shut = tab ? !Self.isActive(ref.element) : AX.bool(ref.element, "AXExpanded") == false
                    // Safari says this about everything; a real section is given away by the fact that its state can be changed.
                    && (AX.isSettable(ref.element, "AXExpanded") || AX.string(ref.element, kAXSubroleAttribute) == "AXSummary")
                guard !tab || shut, e.kind != .menu || shut, Reader.expands(e.name, closed: shut), same[e.name, default: 0] < 3, !pressed.contains(where: { CFEqual($0, ref.element) }) else { continue }
                // The link must stay on this page: those that lead elsewhere are not pressed while reading.
                if e.kind == .link, let u = AX.url(ref.element), !u.isEmpty, page(u) != home, !u.hasPrefix("javascript") { continue }
                // A tab hides what was there before it, so that text is collected first.
                if tab { collect(1.5) }
                let before = tab ? 0 : whole(1).reduce(0) { $0 + $1.count }
                Self.trace?("presses: \(e.kind.rawValue) \(e.name) closed \(shut)")
                pressed.append(ref.element); same[e.name, default: 0] += 1
                let tabs = Self.tabs(in: w).count
                await point(Cue(text: L("Showing more"), at: CGPoint(x: f.midX, y: f.midY), taps: true))
                guard front(), await press(opening: ref.element, pid: r.pid) else { return false }
                try? await Task.sleep(for: .milliseconds(450))
                // A form popped up (a comment, an inquiry): that is not text, so it is closed at once and reading goes on.
                func fields(_ r: Reading) -> Int { r.state.elements.filter { $0.inPage && $0.kind == .field }.count }
                if front(), let after = try? read(), fields(after) >= fields(now) + 2 {
                    Self.trace?("a form popped up, closing it")
                    let shut = after.state.elements.first { $0.inPage && $0.kind == .button && ["close", "x", "×"].contains(Text.fold($0.name)) }.flatMap { after.refs[$0.id] }
                    if let shut { _ = await press(opening: shut.element, pid: r.pid) } else { _ = Keyboard.press(KeyChord("escape")!) }
                    try? await Task.sleep(for: .milliseconds(400))
                    return true
                }
                // The section was already open and closed after the click: open it again.
                if !tab, front(), whole(1).reduce(0, { $0 + $1.count }) + 40 < before { _ = await press(opening: ref.element, pid: r.pid); try? await Task.sleep(for: .milliseconds(300)) }
                // Another page opened unexpectedly: go back and read on.
                if Self.tabs(in: w).count > tabs, let u = (try? read())?.state.url, page(u) != home { _ = Keyboard.press(KeyChord("cmd+w")!); try? await Task.sleep(for: .milliseconds(500)) }
                else if let u = (try? read())?.state.url, !u.isEmpty, page(u) != home {
                    _ = Keyboard.press(KeyChord("cmd+[")!)
                    _ = await wait(4) { () -> Bool? in (try? read()).map { page($0.state.url) == home } == true ? true : nil }
                }
                return true
            }
            return false
        }
        var way = Stepper(height: area.height), viewed: [String] = []
        var steps = 0, seenText: Set<String> = []
        while steps < 45, Date().timeIntervalSince(begun) < 32 {
            guard front() else { return nil }
            guard let now = try? read() else { break }
            if let fresh = now.web { web = fresh }
            // The browser went to another page: read only what was begun.
            guard now.state.url.isEmpty || page(now.state.url) == home else { break }
            if await reveal(now) { continue }
            let texts = now.state.elements.filter { $0.kind == .text && $0.inPage && (now.refs[$0.id]?.frame).map { $0.midY > area.minY && $0.midY < area.maxY } ?? false }
            // "Similar products" has begun, and after it there is no description or properties: only other offers follow.
            if texts.contains(where: { Reader.isTail($0.label) }), Reader.end(whole(1.2)) != nil { Self.trace?("other offers: \(texts.first { Reader.isTail($0.label) }?.label ?? "")"); break }
            // Pauses according to how much new text is on the screen; the pointer stands next to what is being read.
            let new = texts.filter { seenText.insert($0.label).inserted }
            let much = Double(new.reduce(0) { $0 + $1.label.count })
            let pause = Date()
            if let f = new.max(by: { $0.label.count < $1.label.count }).flatMap({ now.refs[$0.id]?.frame }), much > 40 {
                await point(Cue(text: L("Reading"), at: CGPoint(x: max(area.minX + 12, f.minX - 16), y: min(max(f.midY, area.minY + 12), area.maxY - 12))))
            }
            try? await Task.sleep(for: .seconds(max(0.05, min(0.9, much / 1_300) - Date().timeIntervalSince(pause))))
            guard front() else { return nil }
            guard var here = visible(area, pid: r.pid) else { return nil }
            Rows.join(&viewed, here.rows.map(\.name))
            let step = await advance(&way, down: true, area: area, pid: r.pid, from: &here)
            steps += 1
            if step == .stopped { break }
            Rows.join(&viewed, here.rows.map(\.name))
            if case .end = step { Self.trace?("galas po \(steps)"); break }
        }
        // The browser tells the whole page at once, so the text is collected at the end, with what has loaded and opened.
        collect(3)
        guard !Task.isCancelled else { return nil }
        // Some pages throw away what has scrolled out: then add what was seen on the way.
        if !ends, Reader.end(viewed) == nil {
            let full = known
            lines += viewed.filter { ($0.count >= 24) && !full.contains($0) && !lines.contains($0) }
        }
        // Short pieces ("Weight", "1.4 kg") are joined into one line: more text fits this way.
        return lines.reduce(into: [String]()) { out, l in
            if let p = out.last, p.count + l.count < 400 { out[out.count - 1] = p + " · " + l } else { out.append(l) }
        }
    }

    /// Presses a button. The heading of a section that unfolds has no press command, so click on it.
    private func press(opening e: AXUIElement, pid: pid_t) async -> Bool {
        if AX.actions(e).contains(kAXPressAction) { return [.success, .cannotComplete].contains(AXUIElementPerformAction(e, kAXPressAction as CFString)) }
        guard let f = AX.frame(e), f.width > 1 else { return false }
        return await mouse(CGPoint(x: f.minX + min(f.width / 2, 40), y: f.midY), pid: pid) == .done
    }

    func find(_ query: String, _ r: Reading, near: Int?) async -> ActionResult {
        let wants = query.split(separator: "|").map { " " + Text.words(String($0)).joined(separator: " ") }.filter { $0.count > 2 }
        guard !wants.isEmpty, r.window.isReal else { return .failed("Nothing to look for.") }
        func fits(_ s: String) -> Bool { let t = " " + Text.words(s).joined(separator: " "); return wants.contains { t.contains($0) } }
        func within(_ f: CGRect, _ area: CGRect) -> Bool { f.width > 1 && f.height > 1 && f.midY > area.minY + 4 && f.midY < area.maxY - 4 && f.midX > r.window.minX && f.midX < r.window.maxX }
        let area = area(near, r)
        func reached(_ f: CGRect) async -> ActionResult {
            await point(Cue(text: L("Found it"), at: CGPoint(x: max(f.minX, r.window.minX) + min(f.width, 60) / 2, y: f.maxY - 2)))
            return Task.isCancelled ? .stale("Stopped.") : .done
        }

        // Each part of the window separately: narrow lists first, and the conversation or page last, because it may be endless.
        let parts = r.state.elements.filter { $0.kind == .part }.compactMap { r.refs[$0.id] }
        func column(_ e: AXUIElement) -> CGRect? {
            var at: AXUIElement? = e
            for _ in 0..<40 { guard let x = at else { return nil }; if let p = parts.first(where: { CFEqual($0.element, x) }) { return p.frame }; at = AX.element(x, kAXParentAttribute) }
            return nil
        }

        // 1. Browsers and most apps also tell what is not visible in the window: then scroll straight there.
        if let w = Self.window(r.pid) {
            var seen: CGRect?, hidden: AXUIElement?, aside: (name: String, column: CGRect)?
            var far = Far(window: r.window, limit: 2)
            far.each(w) { n, name in
                guard let f = n.frame, f.width > 1, f.height > 1, n.kind != .field, fits(name) else { return true }
                let own = parts.isEmpty ? nil : column(n.element)
                // It was asked to search only in one part.
                if near != nil, !parts.isEmpty, own != area { return true }
                // The side list only mentions it (a member who is in that channel): the thing itself may be in the invisible part of another list.
                if near == nil, let own, parts.count > 1, own.width < r.window.width * 0.4, !Parts.names(name, wants) {
                    if aside == nil { aside = (name, own) }
                    return true
                }
                // The text may be in the window but hidden behind the edge of its list.
                if f.intersects(r.window), within(f, own ?? part(of: n.element, r) ?? r.window) { seen = f; return false }
                if hidden == nil { hidden = n.element }
                return true
            }
            if let seen { return await reached(seen) }
            if let hidden {
                let own = column(hidden) ?? part(of: hidden, r) ?? area
                if let f = await bring(hidden, area: own, inside: { within($0, own) }) { return await reached(f) }
            }
            if let aside {
                for place in parts.map(\.frame).filter({ $0 != aside.column && $0.width < r.window.width * 0.4 }).sorted(by: { $0.width > $1.width }) {
                    switch await sweep(place, r, seconds: 25, fits: { fits($0) && Parts.names($0, wants) }) {
                    case .found(let f): return await reached(f)
                    case .stale(let m): return .stale(m)
                    case .none: continue
                    }
                }
                return .failed("Nothing with this name of its own was found in the side lists, although they were looked through. It is only mentioned here: \(PlannerWire.quote(Text.clip(aside.name, 120))). Do not search for the same again: open a closed category, look in another list or tell the user.")
            }
        }

        // 2. Other apps create the lines only while scrolling: go page by page.
        var hurried = false
        let places = near != nil || parts.isEmpty ? [area] : parts.map(\.frame).sorted { $0.width < $1.width }
        for (k, place) in places.enumerated() {
            switch await sweep(place, r, seconds: places.count == 1 ? 40 : k == places.count - 1 ? 15 : 25, fits: fits) {
            case .found(let f): return await reached(f)
            case .stale(let m): return .stale(m)
            case .none: hurried = hurried || late; continue
            }
        }
        if hurried { return .failed("Not found yet: the list is very long and the time ran out before its end. Go on from here with find, or use the app's own search.") }
        return .failed("Not found, although \(near != nil && !parts.isEmpty ? "that part of the window" : "the whole page or list") was looked through. Try other words, another part of the window, a menu, or the site's search.")
    }

    private enum Swept { case found(CGRect), stale(String), none }

    // MARK: Scrolling step by step

    /// The visible lines of only this part of the window: it is faster, and a long conversation does not push out the list.
    func visible(_ area: CGRect, pid: pid_t) -> (rows: [Row], refs: [Ref])? {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid, let w = Self.window(pid) else { return nil }
        var walk = Walk(window: area, focused: nil)
        walk.visit(w, depth: 0, dialog: false, quiet: false)
        walk.pages()
        let refs = walk.refs.sorted { $0.key < $1.key }.map(\.value).filter {
            let f = $0.frame
            return $0.kind != .field && !$0.name.isEmpty && f.width > 1 && f.height > 1 && f.midY > area.minY + 4 && f.midY < area.maxY - 4 && f.midX > area.minX && f.midX < area.maxX
        }
        return (refs.map { Row($0.name, top: $0.frame.minY, bottom: $0.frame.maxY) }, refs)
    }

    /// Waits until the lines move and stop. Some apps do not report the movement at once.
    private func calm(_ refs: [Ref]) async {
        let marks = stride(from: 0, to: refs.count, by: max(1, refs.count / 8)).map { refs[$0] }
        guard !marks.isEmpty else { try? await Task.sleep(for: .milliseconds(300)); return }
        func places() -> [CGFloat?] { marks.map { AX.frame($0.element)?.minY } }
        let old = marks.map { Optional($0.frame.minY) }, begun = Date()
        var last = old, same = 0, moved = false
        while !Task.isCancelled, Date().timeIntervalSince(begun) < (moved ? 1.6 : 0.6) {
            try? await Task.sleep(for: .milliseconds(45))
            let now = places()
            if now != old { moved = true }
            same = now == last ? same + 1 : 0
            last = now
            if moved, same >= 3 { return }
        }
    }

    /// One step after which no unseen gap is left between the old and the new place.
    func advance(_ way: inout Stepper, down: Bool, pages: Double = 0.75, area: CGRect, pid: pid_t, from here: inout (rows: [Row], refs: [Ref])) async -> Stepper.Result {
        var refs = here.refs, id = 0
        let base = "\(Date().timeIntervalSince1970)"
        let result = await way.go(down: down, pages: pages, from: here.rows, scroll: { by, again in
            guard !Task.isCancelled, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
            // The same sign a second time means that direct scrolling did not work.
            if !again { id += 1 }
            return scroll(by > 0 ? .down : .up, pages: abs(by) / area.height, window: area, seen: base + "|\(id)") == .done
        }, calm: { await calm(refs) }, rows: {
            guard let v = visible(area, pid: pid) else { return nil }
            refs = v.refs
            return v.rows
        })
        switch result { case .moved(let r), .end(let r), .gap(let r): here = (r, refs); case .stopped: break }
        return result
    }

    /// Scrolls the distance asked for (in parts of the visible height, down is positive) and checks how far it really moved.
    func travel(_ pages: Double, _ area: CGRect, _ r: Reading, from here: inout (rows: [Row], refs: [Ref])) async -> ActionResult {
        let gone = ActionResult.stale(L("The screen has changed."))
        func distance(_ a: [Row], _ b: [Row]) -> CGFloat? { if case .by(let d) = Rows.shift(a, b) { d } else { nil } }
        // A longer distance goes in steps so that nothing is left unseen.
        guard abs(pages) <= 0.6 else {
            var way = Stepper(height: area.height), left = abs(pages), total: CGFloat = 0
            while left > 0.05 {
                let was = here.rows, step = await advance(&way, down: pages > 0, pages: left, area: area, pid: r.pid, from: &here)
                if step == .stopped { return gone }
                let d = distance(was, here.rows) ?? area.height * min(0.75, left) * (pages > 0 ? 1 : -1)
                total += d; left -= max(0.05, abs(d) / area.height)
                if case .end = step { break }
            }
            travelled = Scrolled(pages: total / area.height)
            return .done
        }
        var last = here, id = 0
        let base = "\(Date().timeIntervalSince1970)", pid = r.pid
        let total = await Amount.go(area.height * pages, scroll: { by, again in
            guard !Task.isCancelled, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
            if !again { id += 1 }
            return scroll(by > 0 ? .down : .up, pages: abs(by) / area.height, window: area, seen: base + "|\(id)") == .done
        }, moved: {
            await calm(last.refs)
            guard let now = visible(area, pid: pid) else { return nil }
            defer { last = now }
            return distance(last.rows, now.rows)
        })
        if Task.isCancelled { return .stale("Stopped.") }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return gone }
        here = last
        if let total { travelled = Scrolled(pages: total / area.height) }
        return .done
    }

    /// Scrolls so that all the given things are visible together.
    func fit(_ ids: [Int], _ texts: [String], _ r: Reading) async -> ActionResult {
        guard r.window.isReal, let w = Self.window(r.pid) else { return .failed(L("I can't find the window.")) }
        var things = ids.compactMap { r.refs[$0]?.element }
        guard things.count == ids.count else { return .stale(L("The element is gone.")) }
        let area = ids.first.map { self.area($0, r) } ?? self.area(nil, r)
        // The width of a narrow column does not matter here: look only at the height.
        func frame() -> CGRect? { let f = things.compactMap { AX.frame($0) }.filter { $0.height > 1 }; return f.isEmpty || f.count < things.count ? nil : f.dropFirst().reduce(f[0]) { $0.union($1) } }
        var missing: [String] = []
        for t in texts {
            let want = " " + Text.words(t).joined(separator: " ")
            let near = frame() ?? CGRect(x: area.minX, y: area.minY, width: area.width, height: area.height)
            var best: (AXUIElement, CGFloat)?, far = Far(window: r.window, limit: 1.2)
            far.each(w) { n, name in
                guard let f = n.frame, f.width > 1, f.height > 1, n.kind != .field, f.midX > area.minX, f.midX < area.maxX, (" " + Text.words(name).joined(separator: " ")).contains(want) else { return true }
                let away = abs(f.midY - near.midY) + abs(f.midX - near.midX) * 0.5
                if best.map({ away < $0.1 }) ?? true { best = (n.element, away) }
                return true
            }
            if let best { things.append(best.0) } else { missing.append(t) }
        }
        guard var now = frame() else { return .failed("These things were not found here. Look for them with find first.") }
        var moved: CGFloat = 0
        // After scrolling a page sometimes rearranges itself, so check once more.
        for _ in 0..<3 {
            let want = Amount.fit(now, in: area)
            if abs(want) <= 5 { break }
            guard var here = visible(area, pid: r.pid) else { return .stale(L("Another app is in front now.")) }
            let was = now
            let step = abs(want) > area.height * 0.6 ? await travel(want / area.height, area, r, from: &here) : await self.aim(want, things, area, r)
            guard step == .done else { return step }
            guard let after = frame() else { return .stale(L("The element is gone.")) }
            now = after; moved += was.minY - now.minY
            // The edge of the page: it does not scroll further.
            if abs(was.minY - now.minY) < 2 { break }
        }
        let whole = now.minY >= area.minY - 2 && now.maxY <= area.maxY + 2
        travelled = Scrolled(pages: moved / area.height, note: (whole ? "Everything you named is now completely visible at the same time." : now.height > area.height ? "Together these things are taller than the visible part, so they are shown from their top." : "The page does not scroll any further.")
            + (missing.isEmpty ? "" : " Not found: " + missing.map { PlannerWire.quote($0) }.joined(separator: ", ") + "."))
        return .done
    }

    /// An exact shift by the place of the elements themselves.
    private func aim(_ want: CGFloat, _ things: [AXUIElement], _ area: CGRect, _ r: Reading) async -> ActionResult {
        guard let first = things.first, var y = AX.frame(first)?.minY else { return .stale(L("The element is gone.")) }
        let base = "\(Date().timeIntervalSince1970)", pid = r.pid
        var id = 0
        _ = await Amount.go(want, scroll: { by, again in
            guard !Task.isCancelled, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
            if !again { id += 1 }
            return scroll(by > 0 ? .down : .up, pages: abs(by) / area.height, window: area, seen: base + "|\(id)") == .done
        }, moved: {
            await calm([Ref(element: first, kind: .other, name: "", frame: CGRect(x: 0, y: y, width: 1, height: 1))])
            guard let now = AX.frame(first)?.minY else { return nil }
            defer { y = now }
            return y - now
        })
        return Task.isCancelled ? .stale("Stopped.") : NSWorkspace.shared.frontmostApplication?.processIdentifier == pid ? .done : .stale(L("Another app is in front now."))
    }

    /// Marks what is cut off at the edge of the visible part.
    func edges(_ r: inout Reading) {
        guard r.window.isReal else { return }
        let page = r.web.flatMap { Anchor.scroller($0) ?? $0 }.flatMap { AX.frame($0) }?.intersection(r.window)
        for i in r.state.elements.indices where r.state.elements[i].kind != .part && r.state.elements[i].height > 1 {
            let e = r.state.elements[i]
            guard let v = e.part > 0 ? r.refs[e.part]?.frame : e.inPage ? page : nil, v.height > 40 else { continue }
            r.state.elements[i].cut = [e.frame.minY < v.minY - 3 ? "cut-top" : "", e.frame.maxY > v.maxY + 3 ? "cut-bottom" : ""].filter { !$0.isEmpty }.joined(separator: " ")
        }
    }

    /// Looks through the whole part from start to end and returns everything in it.
    func through(_ area: CGRect, _ r: Reading, seconds: Double) async -> ActionResult {
        gathered = nil
        let begun = Date()
        _ = scroll(.top, pages: 0, window: area)
        guard let first = visible(area, pid: r.pid) else { return .stale(L("Another app is in front now.")) }
        await calm(first.refs)
        guard var here = visible(area, pid: r.pid) else { return .stale(L("Another app is in front now.")) }
        guard !here.rows.isEmpty else { return .failed("This part of the window has no readable items. Use the picture.") }
        var way = Stepper(height: area.height), all = here.rows.map(\.name), whole = false, holes = 0
        while Date().timeIntervalSince(begun) < seconds, all.count < 3_000 {
            let step = await advance(&way, down: true, area: area, pid: r.pid, from: &here)
            if step == .stopped { return Task.isCancelled ? .stale("Stopped.") : .stale(L("Another app is in front now.")) }
            Rows.join(&all, here.rows.map(\.name))
            if case .gap = step { holes += 1 }
            if case .end = step { whole = true; break }
        }
        gathered = Gathered(area: area, items: all, whole: whole && holes == 0)
        return .done
    }

    public func gatheredItems() async -> Gathered? { defer { given = true }; return given ? nil : gathered }

    /// Looks through one scrolling part: from the current place to the end, and then from the top.
    private func sweep(_ area: CGRect, _ r: Reading, seconds: Double, fits: (String) -> Bool) async -> Swept {
        let begun = Date()
        func stale() -> Swept { .stale(Task.isCancelled ? "Stopped." : L("Another app is in front now.")) }
        guard var here = visible(area, pid: r.pid) else { return stale() }
        func hit() -> CGRect? { here.refs.first { fits($0.name) }?.frame }
        if let f = hit() { return .found(f) }
        let start = here.rows
        var way = Stepper(height: area.height)
        /// nil: it went to the end (or to a place seen before) and did not find it.
        func pass(down: Bool, until stop: String?) async -> Swept? {
            while Date().timeIntervalSince(begun) < seconds {
                let step = await advance(&way, down: down, area: area, pid: r.pid, from: &here)
                if step == .stopped { return stale() }
                if let f = hit() { return .found(f) }
                if case .end = step { return nil }
                if let stop, here.rows.contains(where: { $0.name == stop }) { return nil }
            }
            late = true
            return nil
        }
        late = false
        // After looking through everything and staying at the end, the thing looked for is higher up.
        if let g = gathered, g.area == area, g.items.contains(where: fits) {
            if let s = await pass(down: false, until: nil) { return s }
        }
        if let s = await pass(down: true, until: nil) { return s }
        guard !late else { return .none }
        _ = scroll(.top, pages: 0, window: area)
        await calm(here.refs)
        guard let top = visible(area, pid: r.pid) else { return stale() }
        here = top
        if let f = hit() { return .found(f) }
        // From this line down it has already been looked through.
        let mark = start.first { x in start.filter { $0.name == x.name }.count == 1 }?.name
        if top.rows != start, let s = await pass(down: true, until: mark) { return s }
        return .none
    }

    /// Scrolls an element into the visible part.
    private func bring(_ e: AXUIElement, area: CGRect, inside: (CGRect) -> Bool) async -> CGRect? {
        if AXUIElementPerformAction(e, "AXScrollToVisible" as CFString) == .success {
            var last: CGRect?
            for k in 0..<12 {
                try? await Task.sleep(for: .milliseconds(80))
                guard let f = AX.frame(e) else { break }
                if inside(f), f == last { return f }
                // The app ignored the request: scroll ourselves.
                if k >= 2, f == last { break }
                last = f
            }
        }
        for _ in 0..<14 {
            guard !Task.isCancelled, let f = AX.frame(e) else { return nil }
            if inside(f) { return f }
            let gap = f.midY - area.midY
            guard abs(gap) > 1, scroll(gap > 0 ? .down : .up, pages: abs(gap) / area.height, window: area, seen: "\(Date().timeIntervalSince1970)") == .done else { return nil }
            try? await Task.sleep(for: .milliseconds(300))
            guard let g = AX.frame(e), abs(g.midY - f.midY) > 1 else { return nil }
        }
        return nil
    }
}

/// Goes through the whole tree of the window, also what is beyond the visible part.
struct Far {
    let window: CGRect
    let limit: Double
    private let begun = Date()
    private var visited = 0

    init(window: CGRect, limit: Double) { self.window = window; self.limit = limit }

    /// `take` returns false when it is enough.
    mutating func each(_ e: AXUIElement, depth: Int = 0, _ take: (Node, String) -> Bool) {
        _ = go(e, depth, take)
    }

    private mutating func go(_ e: AXUIElement, _ depth: Int, _ take: (Node, String) -> Bool) -> Bool {
        guard depth < 60, visited < 12_000, Date().timeIntervalSince(begun) < limit else { return false }
        guard let n = Node(e), !n.secure else { return true }
        visited += 1
        switch n.kind {
        case .field, .slider: return true
        case .text: return take(n, n.name())
        case .image, nil: break
        case .some:
            let name = n.name()
            if !name.isEmpty { return take(n, name) }
        }
        // The items of closed menus are not the text of the page.
        if n.role == kAXMenuRole || n.role == kAXMenuBarRole { return true }
        for k in n.children { if !go(k, depth + 1, take) { return false } }
        return true
    }
}

extension CGRect {
    /// A real window: when there is none, an "infinite" or empty rectangle comes instead of it.
    var isReal: Bool { width > 1 && width < 100_000 && height > 1 && height < 100_000 }
}
