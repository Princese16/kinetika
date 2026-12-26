import CoreGraphics
import Foundation

/// The edge of a real thing from a mask: where the mask is, there the thing is. Everything is worked out on this Mac.
public enum Outline {
    /// The mask in rows from the top; the value says which thing the point belongs to (0: none).
    public struct Mask: Sendable {
        public var width: Int, height: Int, at: [UInt8]
        public init(width: Int, height: Int, at: [UInt8]) { self.width = width; self.height = height; self.at = at }
    }
    public enum Pick: Equatable, Sendable { case found([UInt8]), several(Int), none }

    /// Which things of the mask are the one that was asked for. `box`: where it is, in points of the mask; nil: the main one.
    public static func pick(_ m: Mask, box: CGRect?) -> Pick {
        var size = [Int](repeating: 0, count: 256), inside = size
        for y in 0..<m.height { for x in 0..<m.width {
            let v = Int(m.at[y * m.width + x]); guard v > 0 else { continue }
            size[v] += 1
            if let b = box, b.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) { inside[v] += 1 }
        } }
        let all = (1..<256).filter { size[$0] > 0 }
        guard let box else {
            // Small things (icons, labels) next to a big one do not count.
            let big = all.filter { size[$0] * 200 > m.width * m.height }.sorted { size[$0] > size[$1] }
            guard let first = big.first else { return .none }
            let rivals = big.filter { size[$0] * 4 > size[first] }
            return rivals.count > 1 ? .several(rivals.count) : .found([UInt8(first)])
        }
        // Added one by one for as long as the common place fits the given one better and better.
        var got: [Int] = [], best = 0.0
        for v in all.filter({ inside[$0] * 2 > size[$0] }).sorted(by: { inside[$0] > inside[$1] }) {
            let q = overlap(m, got + [v], box)
            if q > best + 0.02 { best = q; got.append(v) }
        }
        return got.isEmpty || best < 0.45 ? .none : .found(got.map(UInt8.init))
    }

    /// How well the place taken by the things fits the rectangle, 0 to 1.
    static func overlap(_ m: Mask, _ ids: [Int], _ box: CGRect) -> Double {
        guard let r = bounds(m, ids.map(UInt8.init)) else { return 0 }
        let i = r.intersection(box); guard !i.isNull else { return 0 }
        let a = i.width * i.height
        return Double(a / (r.width * r.height + box.width * box.height - a))
    }
    static func bounds(_ m: Mask, _ ids: [UInt8]) -> CGRect? {
        var x0 = Int.max, x1 = -1, y0 = Int.max, y1 = -1
        for y in 0..<m.height { for x in 0..<m.width where ids.contains(m.at[y * m.width + x]) { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        return x1 < 0 ? nil : CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
    }

    /// The outer edges, the biggest first. Small scraps are left out, and the line is smoothed as if drawn by hand.
    public static func lines(_ m: Mask, _ ids: [UInt8], smooth: Double = 1.6) -> [[CGPoint]] {
        let w = m.width + 2, h = m.height + 2
        var on = [Bool](repeating: false, count: w * h)
        for y in 0..<m.height { for x in 0..<m.width where ids.contains(m.at[y * m.width + x]) { on[(y + 1) * w + x + 1] = true } }
        var seen = [Bool](repeating: false, count: w * h), parts: [(size: Int, from: Int)] = []
        for i in on.indices where on[i] && !seen[i] {
            var stack = [i], n = 0; seen[i] = true
            while let k = stack.popLast() {
                n += 1
                for d in [-1, 1, -w, w, -w - 1, -w + 1, w - 1, w + 1] where on[k + d] && !seen[k + d] { seen[k + d] = true; stack.append(k + d) }
            }
            parts.append((n, i))
        }
        parts.sort { $0.size > $1.size }
        guard let top = parts.first?.size else { return [] }
        return parts.filter { $0.size * 25 > top && $0.size > 12 }.prefix(12).compactMap { p in
            let raw = trace(on, w, h, from: p.from)
            guard raw.count > 8 else { return nil }
            return soft(raw.map { CGPoint(x: Double($0 % w) - 0.5, y: Double($0 / w) - 0.5) }, smooth)
        }
    }

    /// Walks along the edge clockwise (Moore). `from`: the first point of the part when reading row by row.
    private static func trace(_ on: [Bool], _ w: Int, _ h: Int, from: Int) -> [Int] {
        let ring = [-1, -w - 1, -w, -w + 1, 1, w + 1, w, w - 1]
        var out = [from], at = from, back = 0
        let first = from
        var second: Int?
        while out.count < on.count {
            guard let k = (1...8).first(where: { on[at + ring[(back + $0) % 8]] }) else { return out }
            let dir = (back + k) % 8, next = at + ring[dir]
            if at == first, let s = second, next == s { out.removeLast(); return out }
            if second == nil { second = next }
            // From the new place we start looking at the empty point that was just passed.
            let empty = at + ring[(dir + 7) % 8]
            at = next; out.append(at)
            back = ring.firstIndex(of: empty - at) ?? (dir + 5) % 8
        }
        return out
    }

    /// A closed curve, smoothed with Gaussian weights; every second point is kept.
    static func soft(_ p: [CGPoint], _ sigma: Double) -> [CGPoint] {
        let n = p.count, r = min(n / 2, Int(sigma * 3)), k = (-r...r).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }, sum = k.reduce(0, +)
        let s = p.indices.map { i -> CGPoint in
            var x = 0.0, y = 0.0
            for j in -r...r { let q = p[((i + j) % n + n) % n], g = k[j + r] / sum; x += q.x * g; y += q.y * g }
            return CGPoint(x: x, y: y)
        }
        return stride(from: 0, to: n, by: 2).map { s[$0] }
    }
}
