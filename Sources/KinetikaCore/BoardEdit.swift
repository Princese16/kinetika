import CoreGraphics
import Foundation

/// Several corrections at once: the whole board is worked out and put back the same, only corrected. This is exact and fast when many things grow or move.
public struct BoardEdit: Sendable {
    public var json: String, items: [BoardItem], bounds: CGRect, touched: [String]

    private struct Thing { var id: String, rect: CGRect, font: CGFloat = 1 }

    public init?(_ plan: BoardPlan, _ raw: String) {
        guard var doc = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any], var all = doc["elements"] as? [[String: Any]], let old = BoardRead.items(raw), !old.isEmpty else { return nil }
        func n(_ v: Any?) -> CGFloat { CGFloat((v as? NSNumber)?.doubleValue ?? 0) }
        func short(_ v: CGFloat) -> Double { (Double(v) * 100).rounded() / 100 }
        let at = Dictionary(all.enumerated().map { ($1["id"] as? String ?? "", $0) }, uniquingKeysWith: { a, _ in a })
        var now: [String: Thing] = [:]; for i in old { now[i.id] = Thing(id: i.id, rect: i.rect) }
        /// Words inside shapes and on arrows.
        var label: [String: Int] = [:]
        for (k, e) in all.enumerated() { if e["type"] as? String == "text", let c = e["containerId"] as? String { label[c] = k } }
        var hit: [String] = [], stretched: [(id: String, by: CGFloat, mid: CGPoint)] = []
        func touch(_ i: String) { if !hit.contains(i) { hit.append(i) } }

        for s in plan.scales {
            let r = s.ids.compactMap { now[$0]?.rect }.reduce(CGRect.null) { $0.union($1) }; guard !r.isNull else { continue }
            let c = CGPoint(x: r.midX, y: r.midY)
            for i in s.ids { guard var t = now[i] else { continue }
                t.rect = CGRect(x: c.x + (t.rect.minX - c.x) * s.by, y: c.y + (t.rect.minY - c.y) * s.by, width: t.rect.width * s.by, height: t.rect.height * s.by); t.font *= s.by
                now[i] = t; stretched.append((i, s.by, c)); touch(i)
            }
        }
        for v in plan.moves { for i in v.ids { if var t = now[i] { t.rect = t.rect.offsetBy(dx: v.by.x, dy: v.by.y); now[i] = t; touch(i) } } }

        let named = Set(plan.changes.filter { $0.origin != nil }.map(\.id)).union(plan.moves.flatMap(\.ids))
        let first = now
        for c in plan.changes { guard var t = now[c.id], let i = old.first(where: { $0.id == c.id }) else { continue }
            touch(c.id)
            if let f = c.font, i.size > 0 {
                let by = f / i.size
                t.font = by
                if i.kind == .text { let z = CGSize(width: i.rect.width * by, height: i.rect.height * by); t.rect = CGRect(x: t.rect.midX - z.width / 2, y: t.rect.midY - z.height / 2, width: z.width, height: z.height) }
            }
            if let z = c.size { t.rect.size = z }
            if let o = c.origin { t.rect.origin = o }
            // The box grows a little if bigger words would no longer fit in it.
            if i.isShape, c.font != nil, let k = label[c.id] {
                let part: CGFloat = i.kind == .box ? 1 : i.kind == .oval ? 0.7 : 0.5
                let w = max(t.rect.width, (n(all[k]["width"]) * t.font + 24) / part), h = max(t.rect.height, (n(all[k]["height"]) * t.font + 20) / part)
                t.rect = CGRect(x: t.rect.midX - w / 2, y: t.rect.midY - h / 2, width: w, height: h)
            }
            now[c.id] = t
        }
        // What was inside a box travels with it.
        let boxes = plan.changes.compactMap { c in old.first { $0.id == c.id && ($0.isShape || $0.kind == .frame) } }.sorted { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }
        for i in old where !named.contains(i.id) && !i.isLink {
            guard let a0 = first[i.id]?.rect, let b = boxes.first(where: { $0.id != i.id && $0.rect.width * $0.rect.height > i.rect.width * i.rect.height && first[$0.id]!.rect.insetBy(dx: -3, dy: -3).contains(a0) }) else { continue }
            let f = first[b.id]!.rect, g = now[b.id]!.rect; guard f != g else { continue }
            let c = CGPoint(x: g.minX + (a0.midX - f.minX) * g.width / max(1, f.width), y: g.minY + (a0.midY - f.minY) * g.height / max(1, f.height))
            var t = now[i.id]!; t.rect.origin = CGPoint(x: c.x - t.rect.width / 2, y: c.y - t.rect.height / 2); now[i.id] = t; touch(i.id)
        }
        // Text that was in a box stays in it.
        for i in old where i.kind == .text {
            guard let b = old.filter({ $0.isShape && $0.text.isEmpty && $0.rect.insetBy(dx: -3, dy: -3).contains(i.rect) }).min(by: { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }), let g = now[b.id]?.rect, var t = now[i.id]?.rect, hit.contains(i.id) || hit.contains(b.id) else { continue }
            // If it was moved out on purpose, it is left alone.
            guard g.contains(CGPoint(x: t.midX, y: t.midY)) else { continue }
            let w = g.insetBy(dx: 12, dy: 8)
            if t.width <= w.width { t.origin.x = min(max(t.minX, w.minX), w.maxX - t.width) }
            if t.height <= w.height { t.origin.y = min(max(t.minY, w.minY), w.maxY - t.height) }
            now[i.id]!.rect = t
        }

        func put(_ k: Int, _ r: CGRect) { all[k]["x"] = short(r.minX); all[k]["y"] = short(r.minY); all[k]["width"] = short(r.width); all[k]["height"] = short(r.height) }
        func words(_ owner: String, _ mid: CGPoint, _ by: CGFloat) {
            guard let k = label[owner] else { return }
            let w = n(all[k]["width"]) * by, h = n(all[k]["height"]) * by
            if by != 1 { all[k]["fontSize"] = short(n(all[k]["fontSize"]) * by) }
            put(k, CGRect(x: mid.x - w / 2, y: mid.y - h / 2, width: w, height: h))
        }
        for i in old where !i.isLink { guard let k = at[i.id], let t = now[i.id] else { continue }
            if t.rect == i.rect, t.font == 1 { continue }
            if i.kind == .text { all[k]["fontSize"] = short(n(all[k]["fontSize"]) * t.font) }
            if let p = all[k]["points"] as? [[Any]] {
                let sx = i.rect.width > 0 ? t.rect.width / i.rect.width : 1, sy = i.rect.height > 0 ? t.rect.height / i.rect.height : 1
                all[k]["points"] = p.map { [short(n($0.first) * sx), short(n($0.last) * sy)] }
                let dx = n(all[k]["x"]) - i.rect.minX, dy = n(all[k]["y"]) - i.rect.minY
                all[k]["x"] = short(t.rect.minX + dx * sx); all[k]["y"] = short(t.rect.minY + dy * sy); all[k]["width"] = short(t.rect.width); all[k]["height"] = short(t.rect.height)
            } else { put(k, t.rect) }
            words(i.id, CGPoint(x: t.rect.midX, y: t.rect.midY), t.font)
        }
        // Arrows and lines follow their shapes.
        for i in old where i.isLink { guard let k = at[i.id], let p = all[k]["points"] as? [[Any]], p.count > 1 else { continue }
            let f = i.from.flatMap { now[$0]?.rect }, g = i.to.flatMap { now[$0]?.rect }
            let f0 = i.from.flatMap { x in old.first { $0.id == x }?.rect }, g0 = i.to.flatMap { x in old.first { $0.id == x }?.rect }
            var a = i.a, b = i.b, by: CGFloat = 1
            func follow(_ p: CGPoint, _ r: CGRect, _ q: CGRect) -> CGPoint { CGPoint(x: q.minX + (p.x - r.minX) * q.width / max(1, r.width), y: q.minY + (p.y - r.minY) * q.height / max(1, r.height)) }
            if let s = stretched.first(where: { $0.id == i.id }) {
                by = s.by; func m(_ p: CGPoint) -> CGPoint { CGPoint(x: s.mid.x + (p.x - s.mid.x) * by, y: s.mid.y + (p.y - s.mid.y) * by) }
                a = m(a); b = m(b)
            } else {
                for v in plan.moves where v.ids.contains(i.id) { a.x += v.by.x; a.y += v.by.y; b.x += v.by.x; b.y += v.by.y }
                if f == f0, g == g0, a == i.a, b == i.b { continue }
                if let f, let g, let f0, let g0, f != f0 || g != g0 {
                    if p.count == 2 { (a, b) = BoardPlan.edges(f, g) } else { a = follow(i.a, f0, f); b = follow(i.b, g0, g) }
                } else { if let f, let f0, f != f0 { a = follow(i.a, f0, f) }; if let g, let g0, g != g0 { b = follow(i.b, g0, g) } }
            }
            touch(i.id)
            let d0 = CGPoint(x: i.b.x - i.a.x, y: i.b.y - i.a.y), d = CGPoint(x: b.x - a.x, y: b.y - a.y), o = CGPoint(x: n(p[0].first), y: n(p[0].last))
            let sx = by != 1 ? by : abs(d0.x) > 1 ? d.x / d0.x : 1, sy = by != 1 ? by : abs(d0.y) > 1 ? d.y / d0.y : 1
            let q = p.count == 2 ? [CGPoint.zero, d] : p.map { CGPoint(x: (n($0.first) - o.x) * sx, y: (n($0.last) - o.y) * sy) }
            all[k]["points"] = q.map { [short($0.x), short($0.y)] }
            all[k]["x"] = short(a.x); all[k]["y"] = short(a.y)
            all[k]["width"] = short((q.map(\.x).max() ?? 0) - (q.map(\.x).min() ?? 0)); all[k]["height"] = short((q.map(\.y).max() ?? 0) - (q.map(\.y).min() ?? 0))
            for (key, r, e) in [("startBinding", f, a), ("endBinding", g, b)] {
                if var s = all[k][key] as? [String: Any], s["fixedPoint"] is [Any], let r, r.width > 0, r.height > 0 { s["fixedPoint"] = [Double((e.x - r.minX) / r.width), Double((e.y - r.minY) / r.height)]; all[k][key] = s }
            }
            let mid = q.count % 2 == 1 ? q[q.count / 2] : CGPoint(x: (q[q.count / 2 - 1].x + q[q.count / 2].x) / 2, y: (q[q.count / 2 - 1].y + q[q.count / 2].y) / 2)
            words(i.id, CGPoint(x: a.x + mid.x, y: a.y + mid.y), by)
        }
        for c in plan.changes { guard let k = at[c.id], c.tint != nil || c.filled != nil, let i = old.first(where: { $0.id == c.id }) else { continue }
            let t = c.tint ?? BoardInk.name(i.stroke), fill = c.filled ?? i.filled
            if c.tint != nil { all[k]["strokeColor"] = t == .white ? "#1e1e1e" : BoardInk.stroke(t) }
            if c.filled != nil || c.tint != nil, !i.isLink, i.kind != .text { all[k]["backgroundColor"] = fill ? BoardInk.fill(t) : "transparent"; if fill { all[k]["fillStyle"] = "solid" } }
        }
        doc["elements"] = all
        guard let data = try? JSONSerialization.data(withJSONObject: doc, options: [.withoutEscapingSlashes]) else { return nil }
        json = String(decoding: data, as: UTF8.self)
        guard let new = BoardRead.items(json), new.count == old.count else { return nil }
        items = new; touched = hit
        bounds = all.reduce(CGRect.null) { r, e in
            var b = CGRect(x: n(e["x"]), y: n(e["y"]), width: n(e["width"]), height: n(e["height"]))
            if let p = e["points"] as? [[Any]] { b.origin.x += p.map { n($0.first) }.min() ?? 0; b.origin.y += p.map { n($0.last) }.min() ?? 0 }
            return r.union(b)
        }
    }
}

extension BoardRead {
    /// What a person would see at once: words stick out of a box, texts or boxes lie on top of each other.
    public var faults: [String] {
        var out: [String] = []
        let texts = items.filter { $0.kind == .text }, shapes = items.filter(\.isShape)
        for t in texts {
            for b in shapes {
                let x = b.rect.intersection(t.rect); if x.isNull || x.width < 4 || x.height < 4 { continue }
                if !b.text.isEmpty { out.append("text \(num(t)) covers \(b.kind.rawValue) \(num(b))") }
                else if b.rect.width * b.rect.height > t.rect.width * t.rect.height, !b.rect.insetBy(dx: -2, dy: -2).contains(t.rect) { out.append("text \(num(t)) sticks out of \(b.kind.rawValue) \(num(b))") }
            }
        }
        for (k, a) in texts.enumerated() { for b in texts.dropFirst(k + 1) {
            let x = a.rect.intersection(b.rect); if x.isNull { continue }
            if x.width * x.height > 0.2 * min(a.rect.width * a.rect.height, b.rect.width * b.rect.height) { out.append("texts \(num(a)) and \(num(b)) overlap") }
        } }
        let said = shapes.filter { !$0.text.isEmpty }
        for (k, a) in said.enumerated() { for b in said.dropFirst(k + 1) {
            let x = a.rect.intersection(b.rect); if !x.isNull, x.width > 6, x.height > 6 { out.append("\(num(a)) and \(num(b)) overlap") }
        } }
        // A box with words inside a bigger empty box has to fit in it completely.
        for a in said { for b in shapes where b.text.isEmpty && b.rect.width * b.rect.height > a.rect.width * a.rect.height {
            if b.rect.contains(CGPoint(x: a.rect.midX, y: a.rect.midY)), !b.rect.insetBy(dx: -2, dy: -2).contains(a.rect) { out.append("\(num(a)) sticks out of \(b.kind.rawValue) \(num(b))") }
        } }
        for l in items where l.isLink {
            guard let a = items.first(where: { $0.id == l.from })?.rect, let b = items.first(where: { $0.id == l.to })?.rect else { continue }
            let x = max(b.minX - a.maxX, a.minX - b.maxX), y = max(b.minY - a.maxY, a.minY - b.maxY)
            if max(x, y) < 18, a.intersection(b).isNull || max(x, y) >= 0 { out.append("no room for \(l.kind.rawValue) \(num(l)): move its two ends apart") }
        }
        return out
    }
    private func num(_ i: BoardItem) -> Int { number(i.id) ?? 0 }
}
