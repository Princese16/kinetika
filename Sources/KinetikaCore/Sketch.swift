import CoreGraphics
import Foundation

/// The colour of a drawing. If it is not said: green, like the pointer.
public enum Tint: String, CaseIterable, Sendable { case green, red, orange, yellow, blue, purple, pink, black, white }

/// A sketch or a free drawing that the model describes in lines ("box 0 0 300 120 | User").
public struct Sketch: Equatable, Sendable {
    public enum Form: Equatable, Sendable {
        case box(CGRect), oval(CGRect)
        /// A line; `arrow`: with a head at the end.
        case line(CGPoint, CGPoint, arrow: Bool)
        case path([[CGPoint]])
        case text(CGPoint, size: CGFloat?)
    }
    public struct Item: Equatable, Sendable {
        public var form: Form, tint: Tint, filled: Bool, text: String
    }
    public var items: [Item]
    /// As the model wrote it: so that it knows what is drawn when a change is asked for.
    public var source: String

    public static let most = 200
    /// nil: there is not a single line that can be understood. Those that cannot be are skipped.
    public init?(_ s: String) {
        var out: [Item] = [], links: [(at: Int, from: Int, to: Int)] = []
        for row in s.split(whereSeparator: \.isNewline).prefix(Self.most) {
            let cut = row.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            let text = cut.count > 1 ? Text.clip(Text.collapse(String(cut[1])), 90) : ""
            var words = cut[0].split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard !words.isEmpty else { continue }
            let kind = words.removeFirst().lowercased()
            var tint = Tint.green, filled = false
            while let l = words.last?.lowercased(), l == "fill" || Tint(rawValue: l) != nil { if let t = Tint(rawValue: l) { tint = t } else { filled = true }; words.removeLast() }
            func add(_ f: Form) { out.append(Item(form: f, tint: tint, filled: filled, text: text)) }
            if kind == "path" { let p = Self.path(words.joined(separator: " ")); if !p.isEmpty { add(.path(p)) }; continue }
            // "arrow 1 > 2" joins the first and the second shape.
            if kind == "arrow" || kind == "line", let i = words.firstIndex(where: { [">", "->", "→", "-"].contains($0) }), i == 1, words.count == 3, let a = Int(words[0]), let b = Int(words[2]) {
                links.append((out.count, a, b)); add(.line(.zero, .zero, arrow: kind == "arrow")); continue
            }
            let n = words.compactMap { Double($0.trimmingCharacters(in: [","])) }.filter { $0.isFinite && abs($0) < 5_000 }.map { CGFloat($0) }
            guard n.count == words.count else { continue }
            switch kind {
            case "box" where n.count == 4 && n[2] > 0 && n[3] > 0: add(.box(CGRect(x: n[0], y: n[1], width: n[2], height: n[3])))
            case "oval" where n.count == 4 && n[2] > 0 && n[3] > 0: add(.oval(CGRect(x: n[0], y: n[1], width: n[2], height: n[3])))
            case "line", "arrow": if n.count == 4, n[0] != n[2] || n[1] != n[3] { add(.line(CGPoint(x: n[0], y: n[1]), CGPoint(x: n[2], y: n[3]), arrow: kind == "arrow")) }
            case "text" where n.count >= 2 && !text.isEmpty: add(.text(CGPoint(x: n[0], y: n[1]), size: n.count > 2 ? min(200, max(8, n[2])) : nil))
            default: continue
            }
        }
        // Shapes are numbered in order; the ends of arrows are brought to their edges.
        let shapes = out.compactMap { i -> CGRect? in switch i.form { case .box(let r), .oval(let r): r; default: nil } }
        var bad: Set<Int> = []
        for l in links {
            guard l.from != l.to, shapes.indices.contains(l.from - 1), shapes.indices.contains(l.to - 1), case .line(_, _, let arrow) = out[l.at].form else { bad.insert(l.at); continue }
            let (a, b) = Self.join(shapes[l.from - 1], shapes[l.to - 1])
            out[l.at].form = .line(a, b, arrow: arrow)
        }
        items = out.enumerated().filter { !bad.contains($0.offset) }.map(\.element)
        source = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if items.isEmpty { return nil }
    }

    // MARK: Adding

    /// A drawing with changes. The numbers of arrows in `changes` go on from the old shapes; after a shape is erased they are numbered again.
    /// nil: nothing changed, empty: everything was erased.
    public static func revised(_ old: String, changed changes: String) -> String? {
        func rows(_ s: String) -> [String] { s.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        func plain(_ s: String) -> String { Text.collapse(s.replacingOccurrences(of: "|", with: " | ")).lowercased() }
        func link(_ s: String) -> (kind: String, from: Int, to: Int, rest: String)? {
            let cut = s.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false), w = cut[0].split(separator: " ").map(String.init)
            guard w.count >= 4, ["arrow", "line"].contains(w[0].lowercased()), [">", "->", "→", "-"].contains(w[2]), let a = Int(w[1]), let b = Int(w[3]) else { return nil }
            return (w[0], a, b, w.dropFirst(4).map { " " + $0 }.joined() + (cut.count > 1 ? " |" + cut[1] : ""))
        }
        func isShape(_ s: String) -> Bool { guard case .box? = Sketch(s)?.items.first?.form else { if case .oval? = Sketch(s)?.items.first?.form { return true }; return false }; return true }
        let was = rows(old)
        var gone: Set<Int> = [], new: [String] = []
        for r in rows(changes) {
            guard r.hasPrefix("- ") else { new.append(r); continue }
            let k = plain(String(r.dropFirst(2)))
            if let i = was.indices.first(where: { !gone.contains($0) && plain(was[$0]) == k }) ?? was.indices.first(where: { !gone.contains($0) && (plain(was[$0]) + " ").hasPrefix(k + " ") }) { gone.insert(i) }
        }
        // The old number → the new one. The same line sent again is not drawn a second time, and a repainted thing stays in its place and not on top.
        var spots: [(row: String?, numbers: [Int])] = [], before = 0
        for (i, r) in (was + new).enumerated() {
            let form = Sketch(r)?.items.first?.form
            if isShape(r) { before += 1 }
            let own = isShape(r) ? [before] : []
            if i < was.count { spots.append((gone.contains(i) ? nil : r, own)); continue }
            if link(r) == nil {
                if let k = spots.firstIndex(where: { $0.row.map(plain) == plain(r) }) { spots[k].numbers += own; continue }
                if form != nil, let k = gone.filter({ spots[$0].row == nil && Sketch(was[$0])?.items.first?.form == form }).min() { spots[k].row = r; spots[k].numbers += own; continue }
            }
            spots.append((r, own))
        }
        var out: [String] = [], number: [Int: Int] = [:], after = 0
        for s in spots { guard let r = s.row else { continue }; out.append(r); if isShape(r) { after += 1; s.numbers.forEach { number[$0] = after } } }
        out = out.compactMap { r in
            guard let l = link(r) else { return r }
            guard let a = number[l.from], let b = number[l.to] else { return nil }
            return "\(l.kind) \(a) > \(b)\(l.rest)"
        }
        // When a thing is repainted its arrow stays: sent again, it would be double.
        var had: Set<String> = []
        out = out.filter { had.insert(plain($0)).inserted }
        return out.map(plain) == was.map(plain) ? nil : out.joined(separator: "\n")
    }

    /// Which part of the old drawing is the same: it stays as it is drawn. nil: the part is new.
    public func same(as old: Sketch) -> [Int?] {
        var free = Set(old.items.indices)
        return items.map { i in
            guard let k = old.items.indices.first(where: { free.contains($0) && old.items[$0] == i }) else { return nil }
            free.remove(k)
            return k
        }
    }
    /// The same drawing, only changed, and not a completely different one.
    public func continues(_ old: Sketch) -> Bool { 2 * same(as: old).compactMap { $0 }.count >= min(items.count, old.items.count) }

    /// The shortest line between the edges of two shapes, with a small gap.
    static func join(_ a: CGRect, _ b: CGRect) -> (CGPoint, CGPoint) {
        // If the shapes face each other, the line is straight and not slanted.
        func shared(_ a0: CGFloat, _ a1: CGFloat, _ b0: CGFloat, _ b1: CGFloat) -> CGFloat? { let l = max(a0, b0), h = min(a1, b1); return h - l > 12 ? (l + h) / 2 : nil }
        let gap: CGFloat = 8
        if let y = shared(a.minY, a.maxY, b.minY, b.maxY), a.maxX < b.minX || b.maxX < a.minX {
            return a.maxX < b.minX ? (CGPoint(x: a.maxX + gap, y: y), CGPoint(x: b.minX - gap, y: y)) : (CGPoint(x: a.minX - gap, y: y), CGPoint(x: b.maxX + gap, y: y))
        }
        if let x = shared(a.minX, a.maxX, b.minX, b.maxX), a.maxY < b.minY || b.maxY < a.minY {
            return a.maxY < b.minY ? (CGPoint(x: x, y: a.maxY + gap), CGPoint(x: x, y: b.minY - gap)) : (CGPoint(x: x, y: a.minY - gap), CGPoint(x: x, y: b.maxY + gap))
        }
        func edge(_ r: CGRect, _ to: CGPoint) -> CGPoint {
            let dx = to.x - r.midX, dy = to.y - r.midY, k = min(dx == 0 ? .infinity : (r.width / 2 + gap) / abs(dx), dy == 0 ? .infinity : (r.height / 2 + gap) / abs(dy))
            return k.isFinite ? CGPoint(x: r.midX + dx * min(1, k), y: r.midY + dy * min(1, k)) : to
        }
        return (edge(a, CGPoint(x: b.midX, y: b.midY)), edge(b, CGPoint(x: a.midX, y: a.midY)))
    }

    /// How much room the whole drawing takes in its own coordinates.
    public var bounds: CGRect {
        items.reduce(CGRect.null) { all, i in
            switch i.form {
            case .box(let r), .oval(let r): return all.union(r)
            case .line(let a, let b, _):
                var r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
                if !i.text.isEmpty { r = r.union(CGRect(x: (a.x + b.x) / 2 - 7 * CGFloat(i.text.count), y: (a.y + b.y) / 2 - 34, width: 14 * CGFloat(i.text.count), height: 68)) }
                return all.union(r)
            case .path(let p): return p.joined().reduce(all) { $0.union(CGRect(origin: $1, size: .zero)) }
            case .text(let p, let s): let h = s ?? 28, w = h * 0.56 * CGFloat(i.text.count); return all.union(CGRect(x: p.x - w / 2, y: p.y - h * 0.6, width: w, height: h * 1.2))
            }
        }
    }

    // MARK: A free line (SVG "path")

    static func path(_ s: String) -> [[CGPoint]] {
        var tokens: [String] = [], now = ""
        func flush() { if !now.isEmpty { tokens.append(now); now = "" } }
        for c in s {
            if c.isLetter, c != "e" { flush(); tokens.append(String(c)) }
            else if c == " " || c == "," { flush() }
            else if c == "-", let l = now.last, l != "e" { flush(); now = "-" }
            else if c == ".", now.contains(".") { flush(); now = "." }
            else { now.append(c) }
        }
        flush()
        var out: [[CGPoint]] = [], line: [CGPoint] = [], at = CGPoint.zero, first = CGPoint.zero, bend: CGPoint?, i = 0, cmd = "", total = 0
        func end() { if line.count > 1 { out.append(line) }; line = [] }
        func number() -> CGFloat? { guard i < tokens.count, let v = Double(tokens[i]), v.isFinite, abs(v) < 5_000 else { return nil }; i += 1; return CGFloat(v) }
        func point(_ rel: Bool) -> CGPoint? { guard let x = number(), let y = number() else { return nil }; return rel ? CGPoint(x: at.x + x, y: at.y + y) : CGPoint(x: x, y: y) }
        func curve(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) {
            let p = at, n = max(6, min(40, Int((hypot(a.x - p.x, a.y - p.y) + hypot(b.x - a.x, b.y - a.y) + hypot(c.x - b.x, c.y - b.y)) / 12)))
            for k in 1...n { let t = CGFloat(k) / CGFloat(n), u = 1 - t, q = [u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t]; line.append(CGPoint(x: q[0] * p.x + q[1] * a.x + q[2] * b.x + q[3] * c.x, y: q[0] * p.y + q[1] * a.y + q[2] * b.y + q[3] * c.y)) }
            at = c; total += n
        }
        while i < tokens.count, total < 6_000 {
            if tokens[i].first!.isLetter { cmd = tokens[i]; i += 1 } else if cmd.isEmpty || cmd.lowercased() == "z" { return out }
            let rel = cmd.first!.isLowercase, was = bend
            bend = nil
            if line.isEmpty, cmd.lowercased() != "m" { line = [at] }
            switch cmd.lowercased() {
            case "m": guard let p = point(rel) else { end(); return out }; end(); at = p; first = p; line = [p]; cmd = rel ? "l" : "L"
            case "l": guard let p = point(rel) else { end(); return out }; line.append(p); at = p; total += 1
            case "h": guard let x = number() else { end(); return out }; at.x = rel ? at.x + x : x; line.append(at); total += 1
            case "v": guard let y = number() else { end(); return out }; at.y = rel ? at.y + y : y; line.append(at); total += 1
            case "c": guard let a = point(rel), let b = point(rel), let c = point(rel) else { end(); return out }; curve(a, b, c); bend = CGPoint(x: 2 * c.x - b.x, y: 2 * c.y - b.y)
            case "s": guard let b = point(rel), let c = point(rel) else { end(); return out }; curve(was ?? at, b, c); bend = CGPoint(x: 2 * c.x - b.x, y: 2 * c.y - b.y)
            case "q", "t":
                guard let q = cmd.lowercased() == "t" ? was ?? at : point(rel), let c = point(rel) else { end(); return out }
                let p = at
                curve(CGPoint(x: p.x + 2 / 3 * (q.x - p.x), y: p.y + 2 / 3 * (q.y - p.y)), CGPoint(x: c.x + 2 / 3 * (q.x - c.x), y: c.y + 2 / 3 * (q.y - c.y)), c)
                bend = CGPoint(x: 2 * c.x - q.x, y: 2 * c.y - q.y)
            // An arc is replaced with a straight line: the model is asked not to use it.
            case "a": for _ in 0..<5 { guard number() != nil else { end(); return out } }; guard let p = point(rel) else { end(); return out }; line.append(p); at = p; total += 1
            case "z": line.append(first); at = first; end()
            default: end(); return out
            }
        }
        end()
        return out
    }
}
