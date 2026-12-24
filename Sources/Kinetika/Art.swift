import AppKit
import KinetikaCore
import KinetikaKit

extension Palette {
    static func color(_ t: Tint?) -> NSColor {
        func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }
        return switch t ?? .green {
        case .green: ink
        case .red: c(0.89, 0.20, 0.20)
        case .orange: c(0.95, 0.52, 0.08)
        case .yellow: c(0.97, 0.78, 0.08)
        case .blue: c(0.13, 0.45, 0.93)
        case .purple: c(0.53, 0.30, 0.87)
        case .pink: c(0.92, 0.30, 0.58)
        case .black: c(0.13, 0.13, 0.15)
        case .white: c(0.98, 0.98, 0.98)
        }
    }
    /// For text on the light card: light colours are darkened so that it can be read.
    static func words(_ t: Tint?) -> NSColor {
        switch t ?? .green {
        case .yellow: NSColor(srgbRed: 0.56, green: 0.41, blue: 0, alpha: 1)
        case .orange: NSColor(srgbRed: 0.72, green: 0.34, blue: 0, alpha: 1)
        case .green: NSColor(srgbRed: 0.02, green: 0.42, blue: 0.37, alpha: 1)
        case .white: color(.black)
        default: color(t).blended(withFraction: 0.15, of: .black) ?? color(t)
        }
    }
    /// A font like handwriting that has accented letters.
    static func script(_ size: CGFloat, bold: Bool = false) -> NSFont { NSFont(name: bold ? "ChalkboardSE-Bold" : "ChalkboardSE-Regular", size: size) ?? .systemFont(ofSize: size, weight: bold ? .semibold : .medium) }
}

/// Layers of strokes and labels that appear one after another.
@MainActor enum Art {
    typealias Stroke = (line: [CGPoint], half: [CGFloat])

    static func ease(_ key: String, from: CGFloat, to: CGFloat, _ start: CFTimeInterval, _ time: Double) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: key)
        a.fromValue = from; a.toValue = to; a.duration = time; a.beginTime = start; a.fillMode = .backwards
        a.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0.05, 0.25, 1)
        return a
    }

    /// A stroke is revealed along its centre line, as if drawn by hand. `start` 0: no animation.
    static func stroke(_ s: Stroke, _ color: NSColor, glow: CGFloat, in b: CGRect, _ scale: CGFloat, _ start: CFTimeInterval, _ time: Double) -> CALayer {
        let l = CAShapeLayer()
        l.path = InkShape.stroke(s.line, s.half)
        l.fillColor = color.cgColor
        l.contentsScale = scale
        l.frame = b
        if glow > 0 { Palette.glow(l, glow, color) }
        guard start > 0 else { return l }
        let m = CAShapeLayer(), p = CGMutablePath()
        p.addLines(between: s.line)
        m.frame = b
        m.path = p
        m.fillColor = nil
        m.strokeColor = .black
        m.lineWidth = 22
        m.lineCap = .round
        m.lineJoin = .round
        l.mask = m
        m.add(ease("strokeEnd", from: 0, to: 1, start, time), forKey: nil)
        // The mask is not needed afterwards: it would cut off the glow.
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, start + time + 0.05 - CACurrentMediaTime())) { l.mask = nil }
        return l
    }

    static func fade(_ l: CALayer, _ start: CFTimeInterval, _ time: Double = 0.18) { if start > 0 { l.add(ease("opacity", from: 0, to: l.presentation()?.opacity == 0 ? 0 : CGFloat(l.opacity), start, time), forKey: nil) } }

    // MARK: Text

    static func styled(_ t: String, _ size: CGFloat, _ color: NSColor, bold: Bool = false) -> NSAttributedString {
        let p = NSMutableParagraphStyle()
        p.alignment = .center
        p.lineBreakMode = .byWordWrapping
        p.lineHeightMultiple = 0.88
        return NSAttributedString(string: t, attributes: [.font: Palette.script(size, bold: bold), .foregroundColor: color, .paragraphStyle: p])
    }
    static func size(_ s: NSAttributedString, _ wide: CGFloat) -> CGSize {
        let r = s.boundingRect(with: CGSize(width: wide, height: 2_000), options: [.usesLineFragmentOrigin, .usesFontLeading])
        return CGSize(width: ceil(r.width) + 2, height: ceil(r.height) + 1)
    }
    /// Text whose middle is `at`.
    static func text(_ s: NSAttributedString, at: CGPoint, wide: CGFloat, _ scale: CGFloat) -> CATextLayer {
        let z = size(s, wide), l = CATextLayer()
        l.string = s
        l.isWrapped = true
        l.alignmentMode = .center
        l.contentsScale = scale
        // Extra room for letters that go below the line (g, j, ç).
        let tail = ((s.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize ?? 12) * 0.3
        l.frame = CGRect(x: at.x - z.width / 2, y: at.y - z.height / 2 - tail * 0.35, width: z.width, height: z.height + tail)
        return l
    }

    // MARK: The label next to a mark

    static func noteSize(_ t: String, _ k: CGFloat) -> CGSize { let z = size(styled(t, 14 * k, .black), 200 * k); return CGSize(width: z.width + 18, height: z.height + 7) }
    static func note(_ t: String, _ tint: Tint?, _ r: CGRect, _ k: CGFloat, _ scale: CGFloat) -> CALayer {
        let l = CALayer()
        l.frame = r
        l.backgroundColor = NSColor(white: 1, alpha: 0.96).cgColor
        l.cornerRadius = min(12, r.height / 2)
        l.shadowColor = .black; l.shadowOpacity = 0.24; l.shadowRadius = 4; l.shadowOffset = CGSize(width: 0, height: 1)
        l.addSublayer(text(styled(t, 14 * k, Palette.words(tint)), at: CGPoint(x: r.width / 2, y: r.height / 2), wide: 200 * k, scale))
        return l
    }

    // MARK: Schema

    /// The whole drawing. `map` moves the drawing's coordinates into those of the layer, `kx`, `ky`: points per unit of the drawing. Returns when the drawing is finished.
    /// `keys`: a stable number of each part, by which it looks the same and is found when erasing. `only`: which parts to draw (nil: all).
    static func sketch(_ s: Sketch, id: UUID, keys: [Int]? = nil, only: Set<Int>? = nil, into host: CALayer, map: (CGPoint) -> CGPoint, kx: CGFloat, ky: CGFloat, over: Bool, _ scale: CGFloat, _ begin: CFTimeInterval) -> CFTimeInterval {
        // The more parts, the faster each is drawn: the whole drawing takes up to a few seconds.
        let k = min(kx, ky), pace = min(1, 9 / Double(max(1, only?.count ?? s.items.count))), b = host.bounds
        var at = begin
        func rect(_ r: CGRect) -> CGRect { let p = map(r.origin); return CGRect(x: p.x, y: p.y, width: r.width * kx, height: r.height * ky) }
        var key = 0, level: CGFloat = 0
        // An added part goes to its own place in the order: a repainted door does not cover the handle.
        func height(_ l: CALayer) -> CGFloat? { l.name.flatMap { n in n.hasSuffix("t") ? 1000 : Int(n).flatMap { k in keys?.firstIndex(of: k) }.map { CGFloat($0) } } }
        func add(_ l: CALayer) {
            l.name = "\(key)" + (level == 1000 ? "t" : "")
            if only != nil, let over = host.sublayers?.first(where: { height($0).map { $0 > level } ?? false }) { host.insertSublayer(l, below: over) } else { host.addSublayer(l) }
        }
        func draw(_ x: Stroke, _ c: NSColor, _ time: Double) {
            guard x.line.count > 2 else { return }
            add(stroke(x, c, glow: over ? 3 : 0, in: b, scale, at, time * pace))
            if at > 0 { at += time * pace * 0.85 }
        }
        func fill(_ p: CGPath, _ c: NSColor) {
            let l = CAShapeLayer()
            l.path = p; l.fillColor = c.cgColor; l.frame = b; l.contentsScale = scale
            fade(l, at, 0.25)
            add(l)
        }
        func write(_ t: String, _ p: CGPoint, _ size: CGFloat, wide: CGFloat, _ c: NSColor, bold: Bool = false, back: Bool = false) {
            let l = text(styled(t, size, c, bold: bold), at: p, wide: wide, scale)
            if back {
                let f = l.frame.insetBy(dx: -6, dy: 0), h = CALayer()
                h.frame = f; h.cornerRadius = 6; h.backgroundColor = NSColor(white: over ? 1 : 0.99, alpha: over ? 0.94 : 1).cgColor
                l.frame.origin = CGPoint(x: 6, y: 0)
                h.addSublayer(l)
                fade(h, at); add(h)
            } else { fade(l, at); add(l) }
            if at > 0 { at += 0.1 * pace }
        }
        // On the card the colour is solid; over the screen a little of what is below shows through.
        let solid: CGFloat = over ? 0.88 : 1
        func edge(_ c: NSColor) -> NSColor { c.blended(withFraction: 0.3, of: .black) ?? c }
        // Labels on lines come last, so that no other line crosses them.
        var later: [() -> Void] = []
        for (m0, i) in s.items.enumerated() where only?.contains(m0) ?? true {
            let n = keys?[m0] ?? m0, c = Palette.color(i.tint), hand = Hand(id, n)
            key = n; level = CGFloat(m0)
            switch i.form {
            case .box(let r0), .oval(let r0):
                let r = rect(r0), oval = { if case .oval = i.form { true } else { false } }()
                let x = oval ? InkShape.oval(r, hand) : InkShape.box(r, hand)
                if i.filled || over && !i.text.isEmpty {
                    let p = CGMutablePath(); p.addLines(between: x.line); p.closeSubpath()
                    if over && !i.text.isEmpty { fill(p, NSColor(white: 1, alpha: 0.9)) }
                    if i.filled { fill(p, c.withAlphaComponent(i.text.isEmpty ? solid : 0.18)) }
                }
                draw(x, i.filled && i.text.isEmpty ? edge(c) : c, 0.42)
                if !i.text.isEmpty {
                    let wide = r.width * (oval ? 0.74 : 1) - 14
                    // The text is made small enough to fit into the shape.
                    var size = min(26, max(11, 27 * k))
                    while size > 7.5 { let z = Art.size(styled(i.text, size, c), wide), long = i.text.split(separator: " ").map { Art.size(styled(String($0), size, c), 2_000).width }.max() ?? 0; if z.height <= r.height * (oval ? 0.72 : 1) - 8, long <= wide { break }; size -= 0.5 }
                    write(i.text, CGPoint(x: r.midX, y: r.midY), size, wide: max(20, wide), i.tint == .green || i.tint == .white ? Palette.color(.black) : Palette.words(i.tint))
                }
            case .line(let p, let q, let arrow):
                let a = map(p), z = map(q)
                for (m, x) in InkShape.straight(a, z, arrow: arrow, hand).enumerated() { draw(x, c, m == 0 ? 0.3 : 0.08) }
                if !i.text.isEmpty {
                    let size = min(20, max(10, 23 * k)), box = Art.size(styled(i.text, size, c), 180), d = max(1, hypot(z.x - a.x, z.y - a.y)), dx = abs(z.x - a.x) / d, dy = abs(z.y - a.y) / d
                    var mid = CGPoint(x: (a.x + z.x) / 2, y: (a.y + z.y) / 2)
                    // How much of the line the label would cover. If too little would be left, it is written above or beside the line.
                    let hides = min(dx > 0.01 ? (box.width + 12) / dx : .infinity, dy > 0.01 ? (box.height + 4) / dy : .infinity), beside = hides > d - 44
                    if beside { if dx >= dy { mid.y -= box.height / 2 + 5 + dy * box.width / 2 } else { mid.x += box.width / 2 + 9 + dx * box.height / 2 } }
                    later.append { key = n; level = 1000; write(i.text, mid, size, wide: 180, Palette.words(i.tint), back: !beside || over) }
                }
            case .path(let lines):
                for (m, l) in lines.enumerated() {
                    let on = InkShape.even(l.map(map))
                    if i.filled { let p = CGMutablePath(); p.addLines(between: on); p.closeSubpath(); fill(p, c.withAlphaComponent(solid)) }
                    draw(InkShape.pen(on, 1.5, Hand(id, n * 100 + m)), i.filled ? edge(c) : c, min(0.8, 0.2 + Double(on.count) / 260))
                }
            case .text(let p, let size):
                let z = min(44, max(10, (size ?? 28) * k))
                write(i.text, map(p), z, wide: 900, i.tint == .green ? Palette.color(.black) : Palette.words(i.tint), bold: (size ?? 28) >= 40, back: over)
            }
        }
        later.forEach { $0() }
        return at
    }
}

/// Part numbers: a part that stays keeps its number, a new one gets an unused number.
struct PartKeys {
    private(set) var all: [Int], next: Int
    init(_ n: Int) { all = Array(0..<n); next = n }
    /// Returns what to draw and what to erase.
    mutating func move(from old: Sketch, to new: Sketch) -> (fresh: Set<Int>, gone: Set<Int>) {
        let was = all, same = new.same(as: old)
        all = same.map { k in if let k { return was[k] }; next += 1; return next - 1 }
        return (Set(same.indices.filter { same[$0] == nil }), Set(was).subtracting(all))
    }
}

extension Art {
    /// Erases parts of what is already drawn.
    static func rub(_ gone: Set<Int>, in host: CALayer, still: Bool) {
        let old = (host.sublayers ?? []).filter { l in l.name.flatMap { Int($0.prefix(while: \.isNumber)) }.map(gone.contains) ?? false }
        guard !old.isEmpty else { return }
        old.forEach { $0.name = nil }
        if still { old.forEach { $0.removeFromSuperlayer() }; return }
        CATransaction.begin()
        CATransaction.setDisableActions(false)
        CATransaction.setAnimationDuration(0.25)
        CATransaction.setCompletionBlock { old.forEach { $0.removeFromSuperlayer() } }
        old.forEach { $0.opacity = 0 }
        CATransaction.commit()
    }
}

extension InkShape {
    typealias Stroke = (line: [CGPoint], half: [CGFloat])

    /// Evenly spaced points, so that thickness and tremble do not depend on how the line is described.
    static func even(_ p: [CGPoint], step: CGFloat = 4) -> [CGPoint] {
        guard var last = p.first else { return [] }
        var out = [last]
        for q in p.dropFirst() {
            let d = hypot(q.x - last.x, q.y - last.y), n = max(1, Int(d / step))
            guard d > 0.01 else { continue }
            for k in 1...n { let t = CGFloat(k) / CGFloat(n); out.append(CGPoint(x: last.x + (q.x - last.x) * t, y: last.y + (q.y - last.y) * t)) }
            last = q
        }
        return out
    }

    /// A pencil line: it waves slightly, the pressure changes a little, the ends are thinner.
    static func pen(_ p: [CGPoint], _ fat: CGFloat, _ hand: Hand) -> Stroke {
        var h = hand
        let a = h.next(0...6.28), b = h.next(0...6.28), slow = h.next(0.022...0.034), n = p.count
        var line: [CGPoint] = [], half: [CGFloat] = []
        for (i, q) in p.enumerated() {
            let s = CGFloat(i) * 4
            line.append(CGPoint(x: q.x + 0.7 * sin(s * slow + a), y: q.y + 0.7 * sin(s * slow * 0.83 + b)))
            let end = min(1, CGFloat(min(i, n - 1 - i)) / 6)
            half.append(max(0.5, fat * (0.6 + 0.4 * end) * (0.88 + 0.12 * sin(s * slow * 1.7 + b))))
        }
        return (line, half)
    }

    static func box(_ r: CGRect, _ hand: Hand) -> Stroke {
        var h = hand
        let c = min(14, min(r.width, r.height) * 0.22)
        func off() -> CGFloat { h.next(-1.4...1.4) }
        // The corners are slightly off, as if drawn by hand.
        let a = CGPoint(x: r.minX + off(), y: r.minY + off()), b = CGPoint(x: r.maxX + off(), y: r.minY + off()), d = CGPoint(x: r.maxX + off(), y: r.maxY + off()), e = CGPoint(x: r.minX + off(), y: r.maxY + off())
        var p = [CGPoint(x: a.x + c, y: a.y)]
        func corner(_ v: CGPoint, _ from: CGPoint, _ to: CGPoint) { for k in 0...6 { let t = CGFloat(k) / 6, u = 1 - t; p.append(CGPoint(x: u * u * from.x + 2 * u * t * v.x + t * t * to.x, y: u * u * from.y + 2 * u * t * v.y + t * t * to.y)) } }
        corner(b, CGPoint(x: b.x - c, y: b.y), CGPoint(x: b.x, y: b.y + c))
        corner(d, CGPoint(x: d.x, y: d.y - c), CGPoint(x: d.x - c, y: d.y))
        corner(e, CGPoint(x: e.x + c, y: e.y), CGPoint(x: e.x, y: e.y - c))
        corner(a, CGPoint(x: a.x, y: a.y + c), CGPoint(x: a.x + c, y: a.y))
        p.append(CGPoint(x: a.x + c + min(8, r.width * 0.1), y: a.y - 0.6))
        return pen(even(p), 1.35, h)
    }

    static func oval(_ r: CGRect, _ hand: Hand) -> Stroke {
        var h = hand
        let from = h.next(-2.6 ... -1.9), over = h.next(6.36...6.5)
        return pen(even((0...96).map { k in let g = from + over * CGFloat(k) / 96; return CGPoint(x: r.midX + r.width / 2 * cos(g), y: r.midY + r.height / 2 * sin(g)) }), 1.35, h)
    }

    static func straight(_ a: CGPoint, _ b: CGPoint, arrow: Bool, _ hand: Hand) -> [Stroke] {
        var h = hand
        let d = max(1, hypot(b.x - a.x, b.y - a.y)), bow = min(5, d * 0.02) * h.next(-1...1), nx = -(b.y - a.y) / d, ny = (b.x - a.x) / d
        let line = (0...24).map { k in let t = CGFloat(k) / 24, s = bow * sin(.pi * t); return CGPoint(x: a.x + (b.x - a.x) * t + nx * s, y: a.y + (b.y - a.y) * t + ny * s) }
        var out = [pen(even(line), 1.3, h)]
        // The end is exactly where the line ends.
        if arrow, let tip = out[0].line.last {
            let w = atan2(line[20].y - tip.y, line[20].x - tip.x), l = min(11, d * 0.35)
            for side in [CGFloat(-0.52), 0.52] { out.append(((0...8).map { k in let s = l * CGFloat(k) / 8; return CGPoint(x: tip.x + s * cos(w + side), y: tip.y + s * sin(w + side)) }, [CGFloat](repeating: 1.2, count: 9))) }
        }
        return out
    }

    /// A tick: a short stroke down and a long one up that gets thinner.
    static func check(_ r: CGRect, _ hand: Hand) -> Stroke {
        var h = hand
        let s = r.height, a = CGPoint(x: r.minX + s * 0.06, y: r.minY + s * h.next(0.50...0.60)), b = CGPoint(x: r.minX + s * h.next(0.34...0.42), y: r.minY + s * 0.92), c = CGPoint(x: r.minX + s * h.next(1.0...1.12), y: r.minY + s * h.next(0.02...0.12))
        let one = (0...8).map { k in let t = CGFloat(k) / 8; return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }
        // The long stroke is slightly curved.
        let m = CGPoint(x: b.x + (c.x - b.x) * 0.42, y: b.y + (c.y - b.y) * 0.62)
        let two = (1...22).map { k in let t = CGFloat(k) / 22, u = 1 - t; return CGPoint(x: u * u * b.x + 2 * u * t * m.x + t * t * c.x, y: u * u * b.y + 2 * u * t * m.y + t * t * c.y) }
        let fat = max(1.3, min(2.8, s * 0.095)), line = one + two
        return (line, line.indices.map { i in fat * (i < 9 ? 0.6 + 0.4 * CGFloat(i) / 8 : 1 - 0.55 * CGFloat(i - 8) / 22) })
    }

    static func cross(_ r: CGRect, _ hand: Hand) -> [Stroke] {
        var h = hand
        let s = r.height, fat = max(1.2, min(2.6, s * 0.09))
        func one(_ a: CGPoint, _ b: CGPoint) -> Stroke {
            let bow = s * h.next(-0.05...0.05)
            return ((0...20).map { k in let t = CGFloat(k) / 20, d = bow * sin(.pi * t); return CGPoint(x: a.x + (b.x - a.x) * t + d, y: a.y + (b.y - a.y) * t + d) }, (0...20).map { fat * (1 - 0.45 * CGFloat($0) / 20) })
        }
        func off() -> CGFloat { s * h.next(-0.05...0.05) }
        return [one(CGPoint(x: r.minX + s * 0.12 + off(), y: r.minY + s * 0.12 + off()), CGPoint(x: r.minX + s * 0.9 + off(), y: r.minY + s * 0.9 + off())),
                one(CGPoint(x: r.minX + s * 0.9 + off(), y: r.minY + s * 0.1 + off()), CGPoint(x: r.minX + s * 0.1 + off(), y: r.minY + s * 0.92 + off()))]
    }

    /// A marker stripe over words: uneven edges.
    static func band(_ r: CGRect, _ hand: Hand) -> CGPath {
        var h = hand
        let p = CGMutablePath(), x0 = r.minX - 3, x1 = r.maxX + 4, n = 12, wave = h.next(0...6.28), tilt = h.next(-1.2...1.2), y0 = r.minY - 1, y1 = r.maxY + 1.5
        let top = (0...n).map { k in let t = CGFloat(k) / CGFloat(n); return CGPoint(x: x0 + (x1 - x0) * t, y: y0 + 0.8 * sin(5 * t + wave) + tilt * t) }
        let low = (0...n).reversed().map { k in let t = CGFloat(k) / CGFloat(n); return CGPoint(x: x0 + (x1 - x0) * t + (k == n ? 2.5 : k == 0 ? -1.5 : 0), y: y1 + 0.8 * sin(4 * t + wave + 1) + tilt * t) }
        p.addLines(between: top + low)
        p.closeSubpath()
        return p
    }

    /// Where a tick or a cross goes on a row: after the text, or at the end of the row if the window ends there.
    static func tick(_ r: CGRect, in window: CGRect) -> CGRect {
        let s = min(24, max(13, r.height * 0.95))
        var x = r.maxX + 7
        if !window.isEmpty, x + s * 1.15 > window.maxX - 4 { x = min(r.maxX, window.maxX) - s * 1.15 - 8 }
        return CGRect(x: x, y: r.midY - s * 0.56, width: s * 1.12, height: s)
    }
}
