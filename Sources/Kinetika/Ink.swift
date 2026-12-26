import AppKit
import KinetikaCore
import KinetikaKit

enum Palette {
    /// The same green as the pointer.
    static let ink = NSColor(srgbRed: 0.05, green: 0.66, blue: 0.58, alpha: 1)
    /// A glow around, like the one of the pointer.
    static func glow(_ l: CALayer, _ radius: CGFloat = 4, _ color: NSColor = ink) { l.shadowColor = color.cgColor; l.shadowOpacity = 0.75; l.shadowRadius = radius; l.shadowOffset = .zero }
    static let card = NSColor(srgbRed: 0.173, green: 0.173, blue: 0.182, alpha: 1)     // #2C2C2E
}

/// Drawings over the screen. They stay until they are removed, replaced or no longer fit; clicks go through them.
@MainActor final class Ink {
    private final class Item {
        var drawing: Drawing, keys: PartKeys
        let layer = CALayer()
        var rects: [CGRect]
        var visible = true, settling: [CGRect]?
        /// The text an arrow starts from. nil: a short arrow next to the place.
        var from: CGRect?
        /// Where the label is written, counted from the corner of the marked place: it moves along when scrolling.
        var note: CGRect?
        var union: CGRect { rects.dropFirst().reduce(rects.first ?? .null) { $0.union($1) } }
        var label: CGRect? { note.map { $0.offsetBy(dx: union.minX, dy: union.minY) } }
        init(_ d: Drawing) { drawing = d; rects = d.rects; keys = PartKeys(d.sketch?.items.count ?? 0) }
    }

    private var items: [Item] = []
    private var panels: [NSPanel] = []
    private var watch: Task<Void, Never>?
    private var lastScroll = Date.distantPast
    /// How many drawings are still waiting for their turn: they are drawn one after another.
    private var nextStart = CACurrentMediaTime()

    /// The card for a sketch.
    let sheet = SheetPanel()
    /// Where the screen is empty: labels are written and the card is placed there. nil: unknown.
    var room: ((CGRect) async -> Room?)?
    /// Places that must not be covered (the bubble, the answer).
    var taken: () -> [CGRect] = { [] }
    private var seen: (at: Date, room: Room?)?
    /// For previews: drawn here and not on the screen.
    var canvas: NSView?
    private var textScale: CGFloat { CGFloat(max(0.7, UserDefaults.standard.object(forKey: "textScale") as? Double ?? 1)) }

    /// A sketch whose card is still looking for a place.
    private var coming: Sketch?
    var isEmpty: Bool { items.isEmpty && sheet.sketch == nil && coming == nil }
    /// Where something is drawn now: text does not cover these places.
    var areas: [CGRect] { items.filter(\.visible).flatMap { $0.rects + [$0.label].compactMap { $0 } } + [sheet.area].compactMap { $0 } }
    /// The same for the model: what is marked and how.
    var drawn: [Drawn] {
        ((sheet.sketch ?? coming).map { [Drawn(.highlight, sheet.area ?? .zero, sketch: $0.source)] } ?? [])
            + items.filter(\.visible).flatMap { i in i.drawing.sketch.map { [Drawn(.highlight, i.union, sketch: $0.source)] } ?? i.rects.map { Drawn(i.drawing.shape, $0, note: i.drawing.note) } }
    }
    private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func add(_ d: Drawing) {
        // The same drawing, only extended: add to it instead of drawing it anew.
        if let s = d.sketch, goesOn(s, d) { return }
        // A new drawing replaces the earlier one: two on top of each other could not be read.
        if d.sketch != nil { coming = nil; items.filter { $0.drawing.sketch != nil }.forEach(drop); sheet.close() }
        if let s = d.sketch, d.rects.isEmpty { Task { await lay(s) }; return }
        // The same thing is traced again (another colour, more exactly): the old line does not stay under the new one.
        if d.shape == .outline, let r = d.rects.first { items.filter { $0.drawing.shape == .outline && $0.union.intersection(r).width * $0.union.intersection(r).height > 0.8 * max(r.width * r.height, $0.union.width * $0.union.height) }.forEach(drop) }
        let i = Item(d)
        items.append(i)
        if d.note != nil { Task { await write(i) } } else { paint(i, animated: true) }
        if watch == nil { watch = Task { await follow() } }
    }

    private func goesOn(_ s: Sketch, _ d: Drawing) -> Bool {
        if d.rects.isEmpty, let c = coming, s.continues(c) { coming = s; return true }
        if d.rects.isEmpty, let old = sheet.sketch, s.continues(old) {
            sheet.change(s, in: Self.screen(sheet.area.map { CGPoint(x: $0.midX, y: $0.midY) } ?? .zero), still: still)
            return true
        }
        guard let i = items.first(where: { $0.drawing.sketch != nil }), let old = i.drawing.sketch, s.continues(old), let v = i.layer.superlayer?.delegate as? NSView else { return false }
        // Another place on the screen is another drawing.
        if let r = d.rects.first, !Self.near([r], i.rects), r.intersection(i.union).width * r.intersection(i.union).height < 0.5 * r.width * r.height { return false }
        let (fresh, gone) = i.keys.move(from: old, to: s)
        i.drawing.sketch = s
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        Art.rub(gone, in: i.layer, still: still)
        nextStart = sketch(i, in: v, only: fresh, still ? 0 : max(CACurrentMediaTime() + (gone.isEmpty ? 0 : 0.25), nextStart))
        return true
    }

    /// Drawn right on the place on the screen: 0…1000 is that place.
    private func sketch(_ i: Item, in v: NSView, only: Set<Int>?, _ start: CFTimeInterval) -> CFTimeInterval {
        guard let s = i.drawing.sketch else { return start }
        let f = v.window!.frame, top = canvas != nil ? .zero : Pointer.flip(CGPoint(x: f.minX, y: f.maxY)), r = i.union.offsetBy(dx: -top.x, dy: -top.y)
        return Art.sketch(s, id: i.drawing.id, keys: i.keys.all, only: only, into: i.layer, map: { CGPoint(x: r.minX + $0.x * r.width / 1000, y: r.minY + $0.y * r.height / 1000) }, kx: r.width / 1000, ky: r.height / 1000, over: true, v.window?.backingScaleFactor ?? 2, start)
    }

    // MARK: Labels and the card

    private func free(_ area: CGRect) async -> Room? {
        if let s = seen, Date().timeIntervalSince(s.at) < 1.5 { return s.room }
        let r = await room?(area)
        seen = (Date(), r)
        return r
    }

    private static func screen(_ p: CGPoint) -> CGRect {
        let f = (NSScreen.screens.first { NSMouseInRect(Pointer.flip(p), $0.frame, false) } ?? NSScreen.main)?.visibleFrame ?? .zero
        return ReplyPanel.turned(f)
    }

    /// The label goes next to it where the screen is empty. If there is no room, a thin line runs from it to the marked place.
    private func write(_ i: Item) async {
        guard let t = i.drawing.note else { return }
        let u = i.union, area = canvas?.bounds ?? Self.screen(CGPoint(x: u.midX, y: u.midY)), size = Art.noteSize(t, textScale), map = await free(area)
        guard items.contains(where: { $0 === i }) else { return }
        let gap: CGFloat = i.drawing.shape == .arrow ? 46 : i.drawing.shape == .circle ? 24 : 10
        let around = [CGRect(x: u.maxX + gap + (i.drawing.shape == .check || i.drawing.shape == .cross ? 26 : 0), y: u.midY - size.height / 2, width: size.width, height: size.height),
                      CGRect(x: u.midX - size.width / 2, y: u.maxY + gap, width: size.width, height: size.height), CGRect(x: u.midX - size.width / 2, y: u.minY - gap - size.height, width: size.width, height: size.height),
                      CGRect(x: u.minX - gap - size.width, y: u.midY - size.height / 2, width: size.width, height: size.height)]
        let avoid = items.filter { $0 !== i }.flatMap { $0.rects.map { $0.insetBy(dx: -8, dy: -6) } + [$0.label].compactMap { $0 } } + taken()
        func clear(_ r: CGRect) -> Bool { area.insetBy(dx: 6, dy: 6).contains(r) && !avoid.contains { $0.intersects(r) } }
        let open = around.filter(clear)
        let spot: CGRect
        if let map {
            if let r = open.first(where: { map.busy($0.insetBy(dx: -2, dy: -2)) < 0.03 }) { spot = r } else {
                spot = map.place([size], avoid: avoid + [u.insetBy(dx: -gap - 10, dy: -gap - 4)], near: CGPoint(x: u.maxX + 40, y: u.midY)).frame
            }
        } else { spot = open.first ?? around[0] }
        i.note = spot.offsetBy(dx: -u.minX, dy: -u.minY)
        paint(i, animated: true)
    }

    private func lay(_ first: Sketch) async {
        coming = first
        var s = first
        let area = Self.screen(taken().first.map { CGPoint(x: $0.midX, y: $0.midY) } ?? Pointer.flip(NSEvent.mouseLocation)), size = SheetPanel.size(s, in: area, textScale), map = await free(area)
        let near = CGPoint(x: area.midX, y: area.midY)
        let avoid = items.flatMap(\.rects) + taken()
        let r = map?.place([size], avoid: avoid, near: near).frame ?? CGRect(x: near.x - size.width / 2, y: near.y - size.height / 2, width: size.width, height: size.height)
        // While looking for a place, the drawing may have been extended, cleared or replaced.
        guard let c = coming, c.continues(first) else { return }
        coming = nil
        s = c
        sheet.show(s, r, still: still)
    }

    /// The answer and the arrows are joined: a thin line runs from the text straight to the place. nil: the text is gone.
    func link(_ text: CGRect?, animated: Bool = true) {
        for i in items where i.drawing.shape == .arrow && i.drawing.note == nil {
            let r = i.rects.dropFirst().reduce(i.rects.first ?? .null) { $0.union($1) }
            let from = text.flatMap { InkShape.reaches(from: $0, to: r) ? $0 : nil }
            guard from != i.from else { continue }
            i.from = from
            if animated { nextStart = CACurrentMediaTime() }
            paint(i, animated: animated && from != nil)
        }
    }

    func clear() {
        watch?.cancel()
        watch = nil
        coming = nil
        sheet.close()
        let old = items
        items = []
        old.forEach { vanish($0) }
        Task { try? await Task.sleep(for: .milliseconds(300)); if items.isEmpty { panels.forEach { $0.orderOut(nil) }; panels = [] } }
    }

    /// While scrolling the drawing hides for a moment, and appears at the new place of the text when it stops.
    func scrolled() {
        guard !items.isEmpty else { return }
        lastScroll = Date()
        for i in items { if i.drawing.anchor.isLoose { drop(i) } else { show(i, false) } }
    }

    /// What was found only in the picture may no longer be right after a click.
    func clicked() { items.filter(\.drawing.anchor.isLoose).forEach(drop) }

    // MARK: Following

    private func follow() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, !items.isEmpty else { break }
            guard Date().timeIntervalSince(lastScroll) > 0.22 else { continue }
            let anchors = items.map { ($0.drawing.id, $0.drawing.anchor) }
            let now = await Task.detached(priority: .userInitiated) { anchors.map { ($0.0, $0.1.check()) } }.value
            guard !Task.isCancelled, Date().timeIntervalSince(lastScroll) > 0.22 else { continue }
            for (id, status) in now {
                guard let i = items.first(where: { $0.drawing.id == id }) else { continue }
                switch status {
                case .gone: drop(i)
                case .hidden: show(i, false); i.settling = nil
                case .at(let r):
                    if Self.near(r, i.rects) { i.settling = nil; show(i, true); continue }
                    // It moved: wait until it stops and only then show it in the new place.
                    show(i, false)
                    if let s = i.settling, Self.near(s, r) { i.rects = r; i.settling = nil; paint(i, animated: false); show(i, true) } else { i.settling = r }
                }
            }
        }
        if items.isEmpty { watch = nil; try? await Task.sleep(for: .milliseconds(300)); if items.isEmpty { panels.forEach { $0.orderOut(nil) }; panels = [] } }
    }

    private static func near(_ a: [CGRect], _ b: [CGRect]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { abs($0.minX - $1.minX) < 1.5 && abs($0.minY - $1.minY) < 1.5 && abs($0.width - $1.width) < 1.5 && abs($0.height - $1.height) < 1.5 }
    }

    private func drop(_ i: Item) { items.removeAll { $0 === i }; vanish(i) }

    private func vanish(_ i: Item) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.22)
        CATransaction.setCompletionBlock { i.layer.removeFromSuperlayer() }
        i.layer.opacity = 0
        CATransaction.commit()
    }

    private func show(_ i: Item, _ yes: Bool) {
        guard i.visible != yes else { return }
        i.visible = yes
        CATransaction.begin()
        CATransaction.setAnimationDuration(yes ? 0.2 : 0.1)
        i.layer.opacity = yes ? 1 : 0
        CATransaction.commit()
    }

    // MARK: Drawing

    private func host(for p: CGPoint) -> NSView {
        let s = NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        if let w = panels.first(where: { $0.frame == s.frame }) { w.orderFrontRegardless(); return w.contentView! }
        let w = OverlayPanel.make(frame: s.frame, level: NSWindow.Level.statusBar.rawValue - 1)
        w.title = AXScreen.inkTitle
        let v = InkCanvas(frame: CGRect(origin: .zero, size: s.frame.size))
        v.wantsLayer = true
        w.contentView = v
        w.orderFrontRegardless()
        panels.append(w)
        return v
    }

    private func paint(_ i: Item, animated: Bool) {
        guard let first = i.rects.first else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        i.layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        let v = canvas ?? host(for: Pointer.flip(CGPoint(x: first.midX, y: first.midY)))
        if i.layer.superlayer !== v.layer { i.layer.removeFromSuperlayer(); v.layer?.addSublayer(i.layer) }
        i.layer.frame = v.bounds
        let f = v.window!.frame, top = canvas != nil ? .zero : Pointer.flip(CGPoint(x: f.minX, y: f.maxY))
        let rects = i.rects.map { $0.offsetBy(dx: -top.x, dy: -top.y) }
        var start = animated && !still ? max(CACurrentMediaTime(), nextStart) : 0
        let scale = v.window?.backingScaleFactor ?? 2
        func put(_ l: CALayer) { l.contentsScale = scale; l.frame = v.bounds; i.layer.addSublayer(l) }

        let color = Palette.color(i.drawing.tint ?? (i.drawing.shape == .cross ? .red : nil)), hand = Hand(i.drawing.id)
        func put(_ s: InkShape.Stroke, _ glow: CGFloat, _ time: Double) {
            i.layer.addSublayer(Art.stroke(s, color, glow: glow, in: v.bounds, scale, start, time))
            if start > 0 { start += time * 0.9 }
        }
        /// A stripe or a line is "drawn" from left to right.
        func sweep(_ path: CGPath, _ r: CGRect, _ fill: NSColor, _ glow: CGFloat) {
            let l = CAShapeLayer()
            l.path = path
            l.fillColor = fill.cgColor
            if glow > 0 { Palette.glow(l, glow, color) }
            put(l)
            guard start > 0 else { return }
            let m = CALayer(), time = min(0.75, 0.22 + Double(r.width) / 900)
            m.backgroundColor = .black
            m.anchorPoint = CGPoint(x: 0, y: 0)
            // There is enough room for the glow too.
            m.bounds = CGRect(x: 0, y: 0, width: r.width + 28, height: r.height + 36)
            m.position = CGPoint(x: r.minX - 12, y: r.minY - 12)
            l.mask = m
            m.add(Art.ease("bounds.size.width", from: 0, to: r.width + 28, start, time), forKey: nil)
            start += time * 0.8
        }
        let u = rects.dropFirst().reduce(rects[0]) { $0.union($1) }
        if i.drawing.sketch != nil {
            start = sketch(i, in: v, only: nil, start)
            if animated { nextStart = start }
            return
        }
        // The label is joined to what is drawn, and not only to the words.
        var drawn = u
        let label = i.label?.offsetBy(dx: -top.x, dy: -top.y)
        switch i.drawing.shape {
        case .underline: for (k, r) in rects.enumerated() { sweep(InkShape.underline(r, Hand(i.drawing.id, k)), r, color, 3) }
        case .highlight: for (k, r) in rects.enumerated() { sweep(InkShape.band(r, Hand(i.drawing.id, k)), r, color.withAlphaComponent(0.34), 0) }
        case .circle: put(InkShape.circle(u, hand), 4, 0.7)
        case .outline:
            for (k, e) in i.drawing.edge.enumerated() {
                let r = rects[0], s = InkShape.contour(e.map { CGPoint(x: r.minX + $0.x * r.width, y: r.minY + $0.y * r.height) }, Hand(i.drawing.id, k))
                put(s, 4, min(1.5, 0.35 + Double(s.line.count) / 520))
            }
        case .check, .cross:
            let r = InkShape.tick(rects[rects.count - 1], in: i.drawing.window.isEmpty ? .zero : i.drawing.window.offsetBy(dx: -top.x, dy: -top.y))
            drawn = u.union(r)
            if i.drawing.shape == .check { put(InkShape.check(r, hand), 2.5, 0.28) } else { for s in InkShape.cross(r, hand) { put(s, 2.5, 0.14) } }
        case .arrow:
            let from = label ?? i.from?.offsetBy(dx: -top.x, dy: -top.y)
            for (n, s) in (from.map { InkShape.link(from: $0, to: u, hand) } ?? InkShape.arrow(to: u, in: v.bounds, hand)).enumerated() { put(s, from == nil ? 4 : 2, n == 0 ? 0.4 : 0.1) }
        }
        if let label, let t = i.drawing.note {
            // A label placed further away is joined with a thin line.
            if i.drawing.shape != .arrow, InkShape.reaches(from: label, to: drawn) { for (n, s) in InkShape.link(from: label, to: drawn, hand).enumerated() { put(s, 2, n == 0 ? 0.35 : 0.08) } }
            let l = Art.note(t, i.drawing.tint ?? (i.drawing.shape == .cross ? .red : nil), label, textScale, scale)
            Art.fade(l, start)
            i.layer.addSublayer(l)
            if start > 0 { start += 0.12 }
        }
        if animated { nextStart = start }
    }
}

final class InkCanvas: NSView { override var isFlipped: Bool { true } }

/// The "character" of a drawing: each is different, but it stays the same when it is redrawn (for example after scrolling).
struct Hand {
    private var state: UInt64
    init(_ id: UUID, _ salt: Int = 0) { let u = id.uuid; state = (UInt64(u.0) << 40 | UInt64(u.3) << 32 | UInt64(u.7) << 24 | UInt64(u.10) << 16 | UInt64(u.13) << 8 | UInt64(u.15)) &+ UInt64(salt) &* 7919 | 1 }
    mutating func next(_ r: ClosedRange<CGFloat>) -> CGFloat {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return r.lowerBound + (r.upperBound - r.lowerBound) * CGFloat(state >> 40) / CGFloat(1 << 24)
    }
}

enum InkShape {
    /// A stroke of changing thickness: the thickness is half the width at each point. The ends are round.
    static func stroke(_ at: [CGPoint], _ half: [CGFloat]) -> CGPath {
        let p = CGMutablePath(), n = at.count
        guard n > 2 else { return p }
        var left: [CGPoint] = [], right: [CGPoint] = []
        for i in 0..<n {
            let a = at[max(0, i - 1)], b = at[min(n - 1, i + 1)], l = max(0.001, hypot(b.x - a.x, b.y - a.y))
            let nx = -(b.y - a.y) / l * half[i], ny = (b.x - a.x) / l * half[i]
            left.append(CGPoint(x: at[i].x + nx, y: at[i].y + ny)); right.append(CGPoint(x: at[i].x - nx, y: at[i].y - ny))
        }
        // The round end is part of the same outline, so there are no seams.
        func cap(_ i: Int, _ from: CGPoint) -> [CGPoint] {
            let w = atan2(from.y - at[i].y, from.x - at[i].x)
            return (1..<8).map { k in let g = w - .pi * CGFloat(k) / 8; return CGPoint(x: at[i].x + half[i] * cos(g), y: at[i].y + half[i] * sin(g)) }
        }
        p.addLines(between: left + cap(n - 1, left[n - 1]) + right.reversed() + cap(0, right[0]))
        p.closeSubpath()
        return p
    }

    /// One graceful stroke under the text: it waves slightly, is thicker in the middle, and the end gets thinner and rises or falls a little.
    static func underline(_ r: CGRect, _ hand: Hand) -> CGPath {
        var h = hand
        let x0 = r.minX - h.next(0...2.5), x1 = r.maxX + h.next(0...3.5), w = x1 - x0, y = r.maxY + 2.6
        // For a short word the waves are smaller so that they do not touch the letters.
        let bow = min(1.5, w * 0.012) * (h.next(0...1) < 0.5 ? -1 : 1) * h.next(0.6...1), sway = min(0.8, w * 0.007) * h.next(0.5...1), turns = h.next(0.8...1.7), phase = h.next(0...6.28)
        let tilt = h.next(-0.9...0.5), fat = h.next(1.35...1.75), peak = h.next(0.18...0.5)
        let n = max(24, min(160, Int(w / 5)))
        var at: [CGPoint] = [], half: [CGFloat] = []
        for i in 0...n {
            let t = CGFloat(i) / CGFloat(n)
            at.append(CGPoint(x: x0 + w * t, y: y + bow * sin(.pi * t) + sway * sin(2 * .pi * turns * t + phase) + tilt * t))
            // Pressure: it grows quickly and then fades evenly.
            let press = t < peak ? 0.62 + 0.38 * sin(.pi / 2 * t / peak) : 1 - 0.62 * pow((t - peak) / (1 - peak), 1.6)
            half.append(max(0.45, fat * press))
        }
        return stroke(at, half)
    }

    /// As if circled by hand: the shape is uneven, the pressure changes, the end misses the start.
    static func circle(_ r: CGRect, _ hand: Hand) -> (line: [CGPoint], half: [CGFloat]) {
        var h = hand
        let a = r.width / 2 * 1.1 + 10, b = r.height / 2 * 1.28 + 8, n = 120
        let from = h.next(-155 ... -100), sweep = h.next(378...412), lean = h.next(-0.05...0.05) * min(1, 80 / max(a, 1)), w1 = h.next(0.015...0.035), w2 = h.next(0.008...0.02), p1 = h.next(0...6.28), p2 = h.next(0...6.28)
        let drift = h.next(0.05...0.1), fat = h.next(1.5...1.9)
        var line: [CGPoint] = [], half: [CGFloat] = []
        for i in 0...n {
            let t = CGFloat(i) / CGFloat(n), g = (from + sweep * t) * .pi / 180
            let k = 0.96 + drift * t + w1 * sin(2 * g + p1) + w2 * sin(3 * g + p2)
            let x = a * k * cos(g), y = b * k * sin(g)
            line.append(CGPoint(x: r.midX + x * cos(lean) - y * sin(lean), y: r.midY + x * sin(lean) + y * cos(lean)))
            let ends = min(1, t / 0.06) * (t > 0.82 ? 1 - 0.68 * (t - 0.82) / 0.18 : 1)
            half.append(max(0.45, fat * (0.78 + 0.22 * sin(g + p1)) * (0.5 + 0.5 * ends) * (t > 0.82 ? ends : 1)))
        }
        return (line, half)
    }

    /// A closed line exactly along the edge: only the pressure changes a little, not the place. The end goes over the beginning.
    static func contour(_ p: [CGPoint], _ hand: Hand) -> Stroke {
        var h = hand
        let on = even(p + p.prefix(3), step: 3), a = h.next(0...6.28), n = on.count
        return (on, on.indices.map { k in 1.9 * (0.86 + 0.14 * sin(CGFloat(k) * 0.045 + a)) * (0.55 + 0.45 * min(1, CGFloat(min(k, n - 1 - k)) / 8)) })
    }

    /// Whether there is a gap between the text and the place that is worth joining.
    static func reaches(from a: CGRect, to b: CGRect) -> Bool {
        hypot(max(0, b.minX - a.maxX, a.minX - b.maxX), max(0, b.minY - a.maxY, a.minY - b.maxY)) > 34
    }

    /// A thin arrow from the text to the place: it leaves the text straight and gently moves to the height of the place in the middle.
    static func link(from a: CGRect, to b: CGRect, _ hand: Hand) -> [(line: [CGPoint], half: [CGFloat])] {
        var h = hand
        let dx = max(0, b.minX - a.maxX, a.minX - b.maxX), dy = max(0, b.minY - a.maxY, a.minY - b.maxY), flat = dx >= dy * 0.6 && dx > 0
        let start: CGPoint, end: CGPoint, one: CGPoint, two: CGPoint
        if flat {
            let s: CGFloat = b.midX > a.midX ? 1 : -1
            start = CGPoint(x: (s > 0 ? a.maxX : a.minX) + s * 13, y: a.midY)
            end = CGPoint(x: (s > 0 ? b.minX : b.maxX) - s * 7, y: b.midY + h.next(-2...2))
            let k = abs(end.x - start.x) * h.next(0.42...0.58)
            one = CGPoint(x: start.x + s * k, y: start.y); two = CGPoint(x: end.x - s * k, y: end.y)
        } else {
            let s: CGFloat = b.midY > a.midY ? 1 : -1
            start = CGPoint(x: min(max(b.midX, a.minX + 14), a.maxX - 14), y: (s > 0 ? a.maxY : a.minY) + s * 7)
            end = CGPoint(x: b.midX + h.next(-3...3), y: (s > 0 ? b.minY : b.maxY) - s * 7)
            let k = abs(end.y - start.y) * h.next(0.42...0.58)
            one = CGPoint(x: start.x, y: start.y + s * k); two = CGPoint(x: end.x, y: end.y - s * k)
        }
        let n = 90, fat: CGFloat = 0.95
        var line: [CGPoint] = []
        for i in 0...n {
            let t = CGFloat(i) / CGFloat(n), u = 1 - t, c0 = u * u * u, c1 = 3 * u * u * t, c2 = 3 * u * t * t, c3 = t * t * t
            line.append(CGPoint(x: c0 * start.x + c1 * one.x + c2 * two.x + c3 * end.x, y: c0 * start.y + c1 * one.y + c2 * two.y + c3 * end.y))
        }
        let w = atan2(line[n - 6].y - end.y, line[n - 6].x - end.x)
        func barb(_ side: CGFloat) -> [CGPoint] { (0...8).map { k in let g = w + side * 0.55, l = 10 * CGFloat(k) / 8; return CGPoint(x: end.x + l * cos(g), y: end.y + l * sin(g)) } }
        return [(line, line.indices.map { fat * (0.55 + 0.45 * min(1, CGFloat($0) / 20)) }), (barb(-1), [CGFloat](repeating: fat, count: 9)), (barb(1), [CGFloat](repeating: fat, count: 9))]
    }

    /// An arrow from the side with more room: straight, curved, wavy or with a loop.
    static func arrow(to r: CGRect, in b: CGRect, _ hand: Hand) -> [(line: [CGPoint], half: [CGFloat])] {
        var h = hand
        let sx: CGFloat = r.midX < b.midX ? 1 : -1, below = r.midY < b.midY, sy: CGFloat = below ? 1 : -1
        let tip = CGPoint(x: r.midX + sx * min(r.width / 2, 24) * h.next(0.3...1), y: (below ? r.maxY : r.minY) + sy * 7)
        let style = h.next(0...1), length = h.next(78...116), lean = h.next(22...66) * .pi / 180, turn: CGFloat = h.next(0...1) < 0.5 ? -1 : 1
        let from = CGPoint(x: tip.x + sx * length * sin(lean), y: tip.y + sy * length * cos(lean))
        let ux = (tip.x - from.x) / length, uy = (tip.y - from.y) / length, nx = -uy * turn, ny = ux * turn
        let bow = h.next(15...30), wave = h.next(7...12), ring = h.next(10...14), at = h.next(0.36...0.48), shake = h.next(0.6...1.6), beat = h.next(1.2...2.2)
        let n = 90, fat = h.next(1.5...2.1), swell = h.next(1.1...1.7)
        var line: [CGPoint] = [], half: [CGFloat] = []
        for i in 0...n {
            let t = CGFloat(i) / CGFloat(n), ends = sin(.pi * t)
            var along = length * t, side = shake * sin(2 * .pi * beat * t) * ends
            switch style {
            case ..<0.42: break                                   // straight, only the hand trembles a little
            case ..<0.70: side += bow * ends
            case ..<0.87: side += wave * sin(2 * .pi * t) * (0.55 + 0.45 * ends)
            default:
                // A loop in the middle of the way.
                let k = min(1, max(0, (t - at + 0.17) / 0.34)), g = 2 * .pi * k * k * (3 - 2 * k)
                along += ring * sin(g); side += ring * (1 - cos(g))
            }
            line.append(CGPoint(x: from.x + ux * along + nx * side, y: from.y + uy * along + ny * side))
            half.append(fat * (0.38 + 0.62 * sin(.pi / 2 * min(1, t * swell))))
        }
        let back = line[n - 9], w = atan2(back.y - tip.y, back.x - tip.x)
        func barb(_ side: CGFloat) -> CGPoint { let g = w + side * h.next(0.42...0.70), l = h.next(11...18); return CGPoint(x: tip.x + l * cos(g), y: tip.y + l * sin(g)) }
        let one = barb(-1), two = barb(1), k = 10
        var head: [CGPoint] = []
        for i in 0...k { let t = CGFloat(i) / CGFloat(k); head.append(CGPoint(x: one.x + (tip.x - one.x) * t, y: one.y + (tip.y - one.y) * t)) }
        for i in 1...k { let t = CGFloat(i) / CGFloat(k); head.append(CGPoint(x: tip.x + (two.x - tip.x) * t, y: tip.y + (two.y - tip.y) * t)) }
        // Each half of the arrowhead is a separate stroke, so that the corner stays sharp.
        return [(line, half), (Array(head[0...k]), (0...k).map { fat * (0.5 + 0.5 * CGFloat($0) / CGFloat(k)) }), (Array(head[k...]), (0...k).map { fat * (1 - 0.5 * CGFloat($0) / CGFloat(k)) })]
    }
}

/// A transparent window that covers nothing and takes no clicks.
final class OverlayPanel: NSPanel {
    static func make(frame: CGRect, level: Int) -> OverlayPanel {
        let w = OverlayPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.level = NSWindow.Level(rawValue: level)
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        w.backgroundColor = .clear
        w.isOpaque = false
        w.hasShadow = false
        w.hidesOnDeactivate = false
        w.ignoresMouseEvents = true
        w.animationBehavior = .none
        w.isReleasedWhenClosed = false
        w.setAccessibilityElement(false)
        return w
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect { r }
    override func accessibilityHitTest(_ p: NSPoint) -> Any? { nil }
}
