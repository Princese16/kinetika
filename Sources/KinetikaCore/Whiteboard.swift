import CoreGraphics
import Foundation

/// One thing on an Excalidraw board, as read from the copied drawing.
public struct BoardItem: Equatable, Sendable {
    public enum Kind: String, Sendable { case box, oval, diamond, arrow, line, text, drawing, image, frame, other }
    public var id: String, kind: Kind, rect: CGRect, text = "", stroke = "", fill = "", from: String? = nil, to: String? = nil, a = CGPoint.zero, b = CGPoint.zero, size: CGFloat = 20, groups: [String] = []
    public init(id: String, kind: Kind, rect: CGRect, text: String = "", stroke: String = "", fill: String = "", from: String? = nil, to: String? = nil) { self.id = id; self.kind = kind; self.rect = rect; self.text = text; self.stroke = stroke; self.fill = fill; self.from = from; self.to = to }
    public var isShape: Bool { [.box, .oval, .diamond].contains(kind) }
    public var isLink: Bool { kind == .arrow || kind == .line }
    public var filled: Bool { !fill.isEmpty && fill != "transparent" }
}

/// The whole board as text: the model needs no picture and does not have to guess what is joined to what.
public struct BoardRead: Equatable, Sendable {
    public var place: String, items: [BoardItem], chosen: Set<String>
    public init(place: String, items: [BoardItem], chosen: Set<String> = []) { self.place = place; self.items = items; self.chosen = chosen }

    /// nil: this is not a drawing from a board.
    public static func items(_ json: String) -> [BoardItem]? {
        guard let o = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any], (o["type"] as? String)?.hasPrefix("excalidraw") == true, let all = o["elements"] as? [[String: Any]] else { return nil }
        func n(_ v: Any?) -> CGFloat { CGFloat((v as? NSNumber)?.doubleValue ?? 0) }
        let ids = Set(all.compactMap { $0["id"] as? String })
        var words: [String: String] = [:], sizes: [String: CGFloat] = [:]
        for e in all { if e["type"] as? String == "text", let c = e["containerId"] as? String, ids.contains(c) { words[c] = e["originalText"] as? String ?? e["text"] as? String ?? ""; if e["fontSize"] != nil { sizes[c] = n(e["fontSize"]) } } }
        return all.compactMap { e -> BoardItem? in
            guard let id = e["id"] as? String, let t = e["type"] as? String, e["isDeleted"] as? Bool != true else { return nil }
            if t == "text", let c = e["containerId"] as? String, ids.contains(c) { return nil }
            let kind: BoardItem.Kind = switch t { case "rectangle", "stickynote": .box; case "ellipse": .oval; case "diamond": .diamond; case "arrow": .arrow; case "line": .line; case "text": .text; case "freedraw": .drawing; case "image": .image; case "frame", "magicframe": .frame; default: .other }
            var i = BoardItem(id: id, kind: kind, rect: CGRect(x: n(e["x"]), y: n(e["y"]), width: n(e["width"]), height: n(e["height"])))
            i.text = Text.collapse(words[id] ?? (kind == .text ? e["originalText"] as? String ?? e["text"] as? String : kind == .frame ? e["name"] as? String : nil) ?? "")
            i.stroke = e["strokeColor"] as? String ?? ""; i.fill = e["backgroundColor"] as? String ?? ""
            i.size = e["fontSize"] == nil ? sizes[id] ?? 20 : n(e["fontSize"]); i.groups = e["groupIds"] as? [String] ?? []
            // A free line with many points, or a closed one, is a drawing and not a connection.
            if kind == .arrow, e["startArrowhead"] as? String == nil, e["endArrowhead"] is NSNull { i.kind = .line }
            if kind == .line, let p = e["points"] as? [Any], p.count > 3 { i.kind = .drawing }
            if i.isLink || i.kind == .drawing, let p = e["points"] as? [[Any]], let f = p.first, let l = p.last, f.count > 1, l.count > 1 {
                let xs = p.map { n($0.first) }, ys = p.map { n($0.last) }
                i.a = CGPoint(x: i.rect.minX + n(f[0]), y: i.rect.minY + n(f[1])); i.b = CGPoint(x: i.rect.minX + n(l[0]), y: i.rect.minY + n(l[1]))
                i.rect = CGRect(x: i.rect.minX + (xs.min() ?? 0), y: i.rect.minY + (ys.min() ?? 0), width: i.rect.width, height: i.rect.height)
            }
            i.from = (e["startBinding"] as? [String: Any])?["elementId"] as? String; i.to = (e["endBinding"] as? [String: Any])?["elementId"] as? String
            return i
        }
    }

    public func item(_ number: Int) -> BoardItem? { items.indices.contains(number - 1) ? items[number - 1] : nil }
    public func number(_ id: String?) -> Int? { id.flatMap { i in items.firstIndex { $0.id == i } }.map { $0 + 1 } }
    public var bounds: CGRect { items.reduce(.null) { $0.union($1.rect) } }

    public static let shown = 160
    public var lines: [String] {
        guard !items.isEmpty else { return ["The board is empty"] }
        let b = bounds
        func r(_ v: CGFloat) -> Int { Int(v.rounded()) }
        var out = ["\(items.count) things, they take up x \(r(b.minX)) to \(r(b.maxX)), y \(r(b.minY)) to \(r(b.maxY))"]
        for (k, i) in items.prefix(Self.shown).enumerated() {
            var s = "\(k + 1) \(i.kind.rawValue) "
            if i.isLink {
                if let f = number(i.from), let t = number(i.to) { s += "\(f) > \(t)" } else {
                    s += "\(r(i.a.x)) \(r(i.a.y)) \(r(i.b.x)) \(r(i.b.y))"
                    if let f = number(i.from) { s += " (starts at \(f))" }; if let t = number(i.to) { s += " (ends at \(t))" }
                }
            } else if i.kind == .text { s += "\(r(i.rect.midX)) \(r(i.rect.midY)) \(r(i.size)) wide \(r(i.rect.width))" } else { s += "\(r(i.rect.minX)) \(r(i.rect.minY)) \(r(i.rect.width)) \(r(i.rect.height))"; if !i.text.isEmpty, r(i.size) != 20 { s += " size \(r(i.size))" } }
            let ink = BoardInk.name(i.stroke), paper = i.filled && !i.isLink ? BoardInk.name(i.fill) : nil
            if let paper { s += " \(paper == .black && ink != .black ? ink.rawValue : paper.rawValue) fill" } else if ink != .black { s += " " + ink.rawValue }
            if let g = i.groups.last, let n = items.compactMap({ $0.groups.last }).reduce(into: [String](), { if !$0.contains($1) { $0.append($1) } }).firstIndex(of: g) { s += " (group \(n + 1))" }
            if chosen.contains(i.id) { s += " (selected by the user)" }
            if !i.text.isEmpty { s += " | " + Text.clip(i.text, 160) }
            out.append(s)
        }
        let f = faults; if !f.isEmpty { out.append("Looks wrong now: " + f.prefix(20).joined(separator: "; ") + ".") }
        if items.count > Self.shown { out.append("… and \(items.count - Self.shown) more") }
        return out
    }
}

/// The colours of the board: the pen and a light background of the same hue, as Excalidraw itself offers them.
public enum BoardInk {
    static let table: [(Tint, String, String, String)] = [(.black, "#1e1e1e", "#e9ecef", "r"), (.red, "#e03131", "#ffc9c9", "b"), (.orange, "#e8590c", "#ffd8a8", "v"), (.yellow, "#f08c00", "#ffec99", "c"), (.green, "#2f9e44", "#b2f2bb", "z"),
                                                       (.blue, "#1971c2", "#a5d8ff", "s"), (.purple, "#6741d9", "#d0bfff", "d"), (.pink, "#c2255c", "#fcc2d7", "g"), (.white, "#ffffff", "#ffffff", "w")]
    public static func stroke(_ t: Tint) -> String { table.first { $0.0 == t }!.1 }
    public static func fill(_ t: Tint) -> String { table.first { $0.0 == t }!.2 }
    /// The letter in the colour window (after pressing S or G).
    public static func key(_ t: Tint, fill: Bool) -> String { t == .black && fill ? "e" : table.first { $0.0 == t }!.3 }

    /// The nearest of our colours.
    public static func name(_ hex: String) -> Tint {
        let h = hex.lowercased()
        if let t = table.first(where: { $0.1 == h || $0.2 == h })?.0 { return t }
        guard h.hasPrefix("#"), h.count >= 7, let v = Int(h.dropFirst().prefix(6), radix: 16) else { return .black }
        let r = Double(v >> 16 & 255), g = Double(v >> 8 & 255), b = Double(v & 255), hi = max(r, g, b), lo = min(r, g, b)
        guard hi - lo > 18 else { return hi > 250 ? .white : .black }
        let d = hi - lo, x = (hi == r ? (g - b) / d : hi == g ? 2 + (b - r) / d : 4 + (r - g) / d) * 60, a = x < 0 ? x + 360 : x
        return a < 14 || a >= 345 ? .red : a < 36 ? .orange : a < 65 ? .yellow : a < 175 ? .green : a < 240 ? .blue : a < 300 ? .purple : .pink
    }
}

/// What the model wants to do on the board: new lines, changed lines by number, and "- 3".
public struct BoardPlan: Equatable, Sendable {
    public enum Form: Equatable, Sendable { case box, oval, diamond, text(CGFloat), path([[CGPoint]]) }
    public struct Shape: Equatable, Sendable { public var form: Form, rect: CGRect, tint: Tint, filled: Bool, text: String }
    public enum End: Equatable, Sendable { case old(String), new(Int), at(CGPoint) }
    public struct Link: Equatable, Sendable { public var from: End, to: End, arrow: Bool, tint: Tint, text: String }
    public struct Change: Equatable, Sendable { public var id: String, origin: CGPoint? = nil, size: CGSize? = nil, tint: Tint? = nil, filled: Bool? = nil, text: String? = nil, font: CGFloat? = nil }
    public struct Scale: Equatable, Sendable { public var by: CGFloat, ids: [String] }
    public struct Move: Equatable, Sendable { public var by: CGPoint, ids: [String] }

    public var clear = false, delete: [String] = [], changes: [Change] = [], shapes: [Shape] = [], links: [Link] = [], scales: [Scale] = [], moves: [Move] = [], bad: [String] = []
    /// Many corrections, or sizes that change: the whole board is worked out at once.
    public var isBig: Bool { !scales.isEmpty || !moves.isEmpty || changes.contains { $0.font != nil } || changes.filter { $0.origin != nil || $0.size != nil }.count > 2 || changes.count > 5 }
    public var isEmpty: Bool { !clear && delete.isEmpty && scales.isEmpty && moves.isEmpty && changes.isEmpty && shapes.isEmpty && links.isEmpty }

    /// Whether the text has lines that erase something.
    public static func deletes(_ s: String) -> Bool { s.split(whereSeparator: \.isNewline).contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("- ") } }
    /// Whether it erases something and draws something else in the same go.
    public static func redraws(_ s: String) -> Bool { deletes(s) && s.split(whereSeparator: \.isNewline).contains { let l = $0.trimmingCharacters(in: .whitespaces); return !l.isEmpty && !l.hasPrefix("- ") } }
    /// Whether nothing of what was on the board would be left.
    public func wipes(_ b: BoardRead) -> Bool { !b.items.isEmpty && (clear || Set(delete).isSuperset(of: b.items.map(\.id))) }

    public init(_ s: String, on board: BoardRead) {
        var names: [String: Int] = [:], links0: [(row: String, from: String, to: String, arrow: Bool, tint: Tint, text: String)] = []
        for row in s.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }).filter({ !$0.isEmpty }).prefix(250) {
            let cut = row.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false), said = cut.count > 1 ? Text.clip(Text.collapse(String(cut[1])), 400) : nil
            var w = cut[0].split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "," }).map(String.init)
            if w.first == "-" {
                if w.dropFirst().first?.lowercased() == "all" { clear = true; continue }
                let found = w.dropFirst().compactMap { Int($0) }.compactMap(board.item).map(\.id)
                if found.isEmpty { bad.append(row) } else { delete += found.filter { !delete.contains($0) } }
                continue
            }
            // "scale 1.4 all", "move 0 60 3 4 5": several old things at once.
            if let f = w.first?.lowercased(), ["scale", "move"].contains(f), !board.items.isEmpty {
                let head = f == "scale" ? 1 : 2, v = w.dropFirst().prefix(head).compactMap(Double.init).filter { $0.isFinite && abs($0) < 100_000 }.map { CGFloat($0) }
                let rest = w.dropFirst(1 + head), ids = rest.first?.lowercased() == "all" || rest.isEmpty ? board.items.map(\.id) : rest.compactMap { Int($0) }.compactMap(board.item).map(\.id)
                guard v.count == head, !ids.isEmpty, f == "move" || v[0] >= 0.1 && v[0] <= 10 else { bad.append(row); continue }
                if f == "scale" { if v[0] != 1 { scales.append(Scale(by: v[0], ids: ids)) } } else { moves.append(Move(by: CGPoint(x: v[0], y: v[1]), ids: ids)) }
                continue
            }
            // The size of the letters; "wide" only tells the model how much room the text takes.
            var font: CGFloat?
            if let k = w.firstIndex(where: { $0.lowercased() == "size" }), k + 1 < w.count, let v = Double(w[k + 1]), v >= 6, v <= 200 { font = CGFloat(v); w.removeSubrange(k...(k + 1)) }
            if let k = w.firstIndex(where: { $0.lowercased() == "wide" }), k + 1 < w.count, Double(w[k + 1]) != nil { w.removeSubrange(k...(k + 1)) }
            var tint: Tint?, filled: Bool?
            while let l = w.last?.lowercased() {
                if l == "fill" { filled = true } else if l == "nofill" { filled = false } else if let t = Tint(rawValue: l) { tint = t } else { break }
                w.removeLast()
            }
            let kinds: Set<String> = ["box", "oval", "diamond", "arrow", "line", "text", "path", "drawing", "image", "frame", "other"]
            // At the beginning: the number of an old line or the name of a new one.
            var old: BoardItem?, name: String?
            if let f = w.first, !kinds.contains(f.lowercased()) {
                if let n = Int(f) { old = board.item(n); if old == nil { if w.count > 1, kinds.contains(w[1].lowercased()) { name = f } else { bad.append(row); continue } } } else { name = f.trimmingCharacters(in: [":", "."]) }
                w.removeFirst()
            }
            let kind = w.first.map { $0.lowercased() }.flatMap { kinds.contains($0) ? $0 : nil }
            if kind != nil { w.removeFirst() }
            if kind == "path", old == nil {
                let p = Sketch.path(w.joined(separator: " ")); guard !p.isEmpty else { bad.append(row); continue }
                let r = p.joined().reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
                if let name { names[name] = shapes.count }
                shapes.append(Shape(form: .path(p), rect: r, tint: tint ?? .black, filled: filled ?? false, text: "")); continue
            }
            if (kind == "arrow" || kind == "line") || (old?.isLink ?? false), let i = w.firstIndex(where: { [">", "›", "->", "→"].contains($0) }), i == 1, w.count >= 3 {
                if let old {
                    let same = board.number(old.from).map(String.init) == w[0] && board.number(old.to).map(String.init) == w[2]
                    if same { changes.append(Change(id: old.id, tint: tint, text: said)); continue }
                    delete.append(old.id)
                }
                links0.append((row, w[0], w[2], kind != "line", tint ?? .black, said ?? old?.text ?? "")); continue
            }
            let n = w.compactMap(Double.init).filter { $0.isFinite && abs($0) < 100_000 }.map { CGFloat($0) }
            guard n.count == w.count else { bad.append(row); continue }
            if let old {
                var c = Change(id: old.id, tint: tint, filled: filled, text: said)
                if old.kind == .text, n.count >= 3, n[2] >= 6, n[2] <= 200 { font = font ?? n[2] }
                if let f = font, !old.isLink, old.kind == .text || !old.text.isEmpty, abs(f - old.size) >= 0.5 { c.font = f }
                let grown = old.kind == .text && old.size > 0 ? (c.font ?? old.size) / old.size : 1
                if old.isLink {
                    if n.count == 4 { delete.append(old.id); links.append(Link(from: .at(CGPoint(x: n[0], y: n[1])), to: .at(CGPoint(x: n[2], y: n[3])), arrow: old.kind == .arrow, tint: tint ?? BoardInk.name(old.stroke), text: said ?? old.text)); continue }
                } else if n.count >= 2 {
                    let p = old.kind == .text ? CGPoint(x: n[0] - old.rect.width * grown / 2, y: n[1] - old.rect.height * grown / 2) : CGPoint(x: n[0], y: n[1])
                    if c.font != nil && old.kind == .text || abs(p.x - old.rect.minX) > 1.5 || abs(p.y - old.rect.minY) > 1.5 { c.origin = p }
                    if n.count >= 4, old.kind != .text, n[2] > 4, n[3] > 4, abs(n[2] - old.rect.width) > 2 || abs(n[3] - old.rect.height) > 2 { c.size = CGSize(width: n[2], height: n[3]) }
                }
                // What is already so is not done again.
                if c.text == old.text { c.text = nil }
                if let t = tint, BoardInk.name(old.stroke) == t || old.filled && BoardInk.name(old.fill) == t { c.tint = nil }
                if c.filled == old.filled { c.filled = nil }
                if c.origin != nil || c.size != nil || c.tint != nil || c.filled != nil || c.text != nil || c.font != nil { changes.append(c) }
                continue
            }
            switch kind {
            case "box", "oval", "diamond":
                guard n.count == 4, n[2] > 0, n[3] > 0 else { bad.append(row); continue }
                let f: Form = kind == "box" ? .box : kind == "oval" ? .oval : .diamond
                if let name { names[name] = shapes.count }
                shapes.append(Shape(form: f, rect: Self.fitted(CGRect(x: n[0], y: n[1], width: n[2], height: n[3]), said ?? "", f), tint: tint ?? .black, filled: filled ?? false, text: said ?? ""))
            case "text":
                guard n.count >= 2, let said, !said.isEmpty else { bad.append(row); continue }
                let h = n.count > 2 ? min(120, max(10, n[2])) : 20, z = CGSize(width: h * 0.55 * CGFloat(said.count), height: h * 1.25)
                if let name { names[name] = shapes.count }
                shapes.append(Shape(form: .text(h), rect: CGRect(x: n[0] - z.width / 2, y: n[1] - z.height / 2, width: z.width, height: z.height), tint: tint ?? .black, filled: false, text: said))
            case "arrow", "line":
                guard n.count == 4, n[0] != n[2] || n[1] != n[3] else { bad.append(row); continue }
                links.append(Link(from: .at(CGPoint(x: n[0], y: n[1])), to: .at(CGPoint(x: n[2], y: n[3])), arrow: kind == "arrow", tint: tint ?? .black, text: said ?? ""))
            default: bad.append(row)
            }
        }
        // The ends of arrows: the name of a new shape, the number of an old one, and on an empty board the position among the new ones.
        let boxes = shapes.indices.filter { if case .text = shapes[$0].form { false } else { true } }
        func end(_ s: String) -> End? {
            if let k = names[s] { return .new(k) }
            guard let n = Int(s) else { return nil }
            if let i = board.item(n) { return delete.contains(i.id) ? nil : .old(i.id) }
            let k = n - board.items.count - 1
            return boxes.indices.contains(k) ? .new(boxes[k]) : nil
        }
        for l in links0 { if let a = end(l.from), let b = end(l.to), a != b { links.append(Link(from: a, to: b, arrow: l.arrow, tint: l.tint, text: l.text)) } else { bad.append(l.row) } }
    }

    /// The shape is made bigger beforehand if the words would not fit: otherwise the board would stretch it itself and it would cover its neighbour.
    static func fitted(_ r: CGRect, _ text: String, _ f: Form) -> CGRect {
        guard !text.isEmpty else { return r }
        let part: CGFloat = f == .box ? 1 : f == .oval ? 0.7 : 0.5, letter: CGFloat = 10.6
        // A Chinese, Japanese or Korean character is about twice as wide, and a line can break after any of them.
        func units(_ s: Substring) -> Int { s.reduce(0) { $0 + (Text.isGlued(String($1)) ? 2 : 1) } }
        let words = text.split(separator: " ").flatMap { (w: Substring) -> [Substring] in Text.isGlued(String(w)) ? w.indices.map { w[$0...$0] } : [w] }
        let longest = CGFloat(words.map(units).max() ?? 1) * letter + 12, w = max(r.width, longest / part)
        let room = max(1, Int((w * part - 12) / letter))
        var lines = 1, now = 0
        for x in words { let n = units(x), gap = now > 0 && !Text.isGlued(String(x)) ? 1 : 0; if now > 0, now + gap + n > room { lines += 1; now = n } else { now += gap + n } }
        let h = max(r.height, (CGFloat(lines) * 25 + 14) / part)
        return CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h)
    }

    /// Where the new things will be, all together.
    public var bounds: CGRect {
        var r = shapes.reduce(CGRect.null) { $0.union($1.rect) }
        for l in links { for case .at(let p) in [l.from, l.to] { r = r.union(CGRect(origin: p, size: .zero)) } }
        return r
    }
    public mutating func shift(_ dx: CGFloat, _ dy: CGFloat) {
        func m(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + dx, y: p.y + dy) }
        for i in shapes.indices { shapes[i].rect = shapes[i].rect.offsetBy(dx: dx, dy: dy); if case .path(let p) = shapes[i].form { shapes[i].form = .path(p.map { $0.map(m) }) } }
        for i in links.indices { if case .at(let p) = links[i].from { links[i].from = .at(m(p)) }; if case .at(let p) = links[i].to { links[i].to = .at(m(p)) } }
    }

    /// From edge to edge: with an oval and a diamond only at the middle, because they have no corners.
    public static func edges(_ a: CGRect, _ b: CGRect, gap: CGFloat = 5) -> (CGPoint, CGPoint) {
        let flat = a.maxX < b.minX || b.maxX < a.minX, tall = a.maxY < b.minY || b.maxY < a.minY
        // From the edge on the side where they are further apart.
        let side = flat && (!tall || max(b.minX - a.maxX, a.minX - b.maxX) >= max(b.minY - a.maxY, a.minY - b.maxY))
        if side {
            let y = abs(a.midY - b.midY) < min(a.height, b.height) * 0.25 ? min(max(a.midY, b.minY + 4), b.maxY - 4) : nil
            return a.midX < b.midX ? (CGPoint(x: a.maxX + gap, y: a.midY), CGPoint(x: b.minX - gap, y: y ?? b.midY)) : (CGPoint(x: a.minX - gap, y: a.midY), CGPoint(x: b.maxX + gap, y: y ?? b.midY))
        }
        if tall {
            let x = abs(a.midX - b.midX) < min(a.width, b.width) * 0.25 ? min(max(a.midX, b.minX + 4), b.maxX - 4) : nil
            return a.midY < b.midY ? (CGPoint(x: a.midX, y: a.maxY + gap), CGPoint(x: x ?? b.midX, y: b.minY - gap)) : (CGPoint(x: a.midX, y: a.minY - gap), CGPoint(x: x ?? b.midX, y: b.maxY + gap))
        }
        return Sketch.join(a, b)
    }

    /// Text for the clipboard: the board measures the words itself and fits them into the shape.
    public static func paste(_ s: Shape) -> String {
        let ink = s.tint == .white ? "#1e1e1e" : BoardInk.stroke(s.tint), paper = s.filled ? BoardInk.fill(s.tint) : "transparent"
        var e: [String: Any] = ["id": "kinetika", "x": s.rect.minX, "y": s.rect.minY, "strokeColor": ink, "backgroundColor": paper, "fillStyle": "solid"]
        func n(_ v: CGFloat) -> Double { (Double(v) * 10).rounded() / 10 }
        switch s.form {
        case .box, .oval, .diamond:
            e["type"] = s.form == .box ? "rectangle" : s.form == .oval ? "ellipse" : "diamond"
            e["width"] = n(s.rect.width); e["height"] = n(s.rect.height)
            if s.form == .box { e["roundness"] = ["type": 3] }
            if !s.text.isEmpty { e["label"] = ["text": s.text, "fontSize": 20, "strokeColor": "#1e1e1e"] as [String: Any] }
        case .text(let h): e["type"] = "text"; e["text"] = s.text; e["textAlign"] = "center"; e["fontSize"] = n(h); e["backgroundColor"] = "transparent"
        case .path(let p):
            let all: [[String: Any]] = p.enumerated().map { k, l in
                let r = l.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
                return e.merging(["id": "kinetika\(k)", "type": "line", "x": n(l[0].x), "y": n(l[0].y), "width": n(r.width), "height": n(r.height), "groupIds": p.count > 1 ? ["kinetika"] : [], "points": l.map { [n($0.x - l[0].x), n($0.y - l[0].y)] }]) { $1 }
            }
            return json(all)
        }
        return json([e])
    }
    private static func json(_ e: [[String: Any]]) -> String {
        (try? JSONSerialization.data(withJSONObject: ["type": "excalidraw-api/clipboard", "elements": e], options: [.sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
    /// An arrow without a head: only arrows stick to shapes, plain lines do not. The style is taken from it.
    public static func headless(_ t: Tint) -> String { json([["id": "kinetika", "type": "arrow", "x": 0, "y": 0, "width": 60, "height": 0, "strokeColor": BoardInk.stroke(t), "endArrowhead": NSNull()]]) }
    /// An invisible dot: where it appears tells how places on the board match the screen.
    public static let dot = json([["id": "kinetika", "type": "rectangle", "x": 0, "y": 0, "width": 2, "height": 2, "opacity": 0]])

    // MARK: Checking

    /// What is missing on the board after the work. `want`: where the new things should have appeared.
    public func missing(before: BoardRead, after: BoardRead) -> [String] { review(before: before, after: after).missing }
    /// `extra`: leftovers that appeared but were not asked for.
    public func review(before: BoardRead, after: BoardRead) -> (missing: [String], extra: [BoardItem], broken: [Int]) {
        var out: [String] = [], broken: [Int] = []
        var new = after.items.filter { i in !before.items.contains { $0.id == i.id } }
        if clear { if after.items.contains(where: { i in before.items.contains { $0.id == i.id } }) { out.append("some old things are still there") } }
        for d in delete where after.items.contains(where: { $0.id == d }) { out.append("\(before.number(d) ?? 0) was not deleted") }
        var made: [Int: String] = [:]
        for (k, s) in shapes.enumerated() {
            if case .path(let p) = s.form {
                // Several lines are several separate things: for each one look for the same size.
                var found = 0
                for l in p {
                    let r = l.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
                    if let i = new.firstIndex(where: { ($0.kind == .line || $0.kind == .drawing) && abs($0.rect.width - r.width) < 6 && abs($0.rect.height - r.height) < 6 && abs($0.rect.midX - r.midX) < 14 && abs($0.rect.midY - r.midY) < 14 }) { new.remove(at: i); found += 1 }
                }
                if found == 0 { out.append("missing: a free drawing") }
                continue
            }
            let i = new.firstIndex { ($0.isShape || $0.kind == .text) && $0.text == s.text && abs($0.rect.midX - s.rect.midX) < 14 && abs($0.rect.midY - s.rect.midY) < 24 }
            if let i { made[k] = new[i].id; new.remove(at: i) } else { out.append("missing: \(s.text.isEmpty ? "a shape" : PlannerWire.quote(Text.clip(s.text, 40)))") }
        }
        func id(_ e: End) -> String? { switch e { case .old(let i): i; case .new(let k): made[k]; case .at: nil } }
        for (k, l) in links.enumerated() {
            let a = id(l.from), b = id(l.to)
            if let i = new.firstIndex(where: { $0.isLink && (a == nil || $0.from == a) && (b == nil || $0.to == b) && $0.text == l.text }) { new.remove(at: i) } else { broken.append(k); out.append("an arrow or line is missing or not attached" + (l.text.isEmpty ? "" : ": " + PlannerWire.quote(l.text))) }
        }
        let extra = new.filter { $0.isShape || $0.kind == .drawing || $0.isLink || $0.rect.width < 4 && $0.rect.height < 4 }
        for i in extra { out.append("there is an extra \(i.kind.rawValue), number \(after.number(i.id) ?? 0)") }
        for c in changes {
            guard let i = after.items.first(where: { $0.id == c.id }) else { out.append("\(before.number(c.id) ?? 0) disappeared"); continue }
            let n = before.number(c.id) ?? 0
            if let z = c.size, c.text == nil, abs(i.rect.width - z.width) > 5 || abs(i.rect.height - z.height) > 5 { out.append("\(n) is now \(Int(i.rect.width)) by \(Int(i.rect.height))") }
            if let p = c.origin, c.text == nil, abs(i.rect.minX - p.x) > 4 || abs(i.rect.minY - p.y) > 4 { out.append("\(n) is at \(Int(i.rect.minX)) \(Int(i.rect.minY))") }
            if let f = c.font, abs(i.size - f) > 1 { out.append("the words of \(n) are still \(Int(i.size)) big") }
            if let t = c.text, i.text != t { out.append("\(n) still says something else") }
            if let t = c.tint, BoardInk.name(i.stroke) != t, !(i.filled && BoardInk.name(i.fill) == t) { out.append("\(n) did not change its colour") }
            if let f = c.filled, i.filled != f { out.append("\(n) has the wrong fill") }
        }
        return (out, extra, broken)
    }
}
