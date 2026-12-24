import Foundation

/// One place in a text that has to be changed: the rest of the text is not touched.
public struct Hunk: Equatable, Sendable {
    /// Where it begins (UTF-16) and what is written there now.
    public var at: Int
    public var old: String
    public var new: String
    /// How many characters are left to the end of the text.
    public var after: Int
    /// The word before this place: used for checking when something is only inserted.
    public var lead: String

    public init(at: Int, old: String, new: String, after: Int, lead: String) { self.at = at; self.old = old; self.new = new; self.after = after; self.lead = lead }

    /// How two texts differ, by words. nil: almost everything differs, better to write it anew.
    public static func between(_ was: String, _ want: String) -> [Hunk]? {
        guard was.contains(where: { !$0.isWhitespace }) else { return nil }
        if was == want { return [] }
        let a = tokens(was), b = tokens(want)
        var p = 0
        while p < a.count, p < b.count, a[p] == b[p] { p += 1 }
        var q = 0
        while q < a.count - p, q < b.count - p, a[a.count - 1 - q] == b[b.count - 1 - q] { q += 1 }
        let x = Array(a[p..<a.count - q]), y = Array(b[p..<b.count - q])
        guard x.count + y.count < 3_000 else { return nil }
        var gone = Set<Int>(), came = Set<Int>()
        for c in y.difference(from: x) { switch c { case .remove(let o, _, _): gone.insert(o); case .insert(let o, _, _): came.insert(o) } }
        // Pairs: [old from, to), [new from, to).
        var parts: [(Int, Int, Int, Int)] = [], i = 0, j = 0
        while i < x.count || j < y.count {
            if gone.contains(i) || came.contains(j) {
                let (i0, j0) = (i, j)
                while gone.contains(i) { i += 1 }
                while came.contains(j) { j += 1 }
                // Only a space or a comma is left between two corrections: that is one correction.
                if let l = parts.last, i0 - l.1 <= 1, x[l.1..<i0].joined().count <= 2 { parts[parts.count - 1] = (l.0, i, l.2, j) } else { parts.append((i0, i, j0, j)) }
            } else { i += 1; j += 1 }
        }
        let out = parts.map { i0, i1, j0, j1 in
            let before = a[..<(p + i0)], rest = a[(p + i1)...]
            let k = before.lastIndex { t in t.contains { !$0.isWhitespace } }
            return Hunk(at: before.reduce(0) { $0 + $1.utf16.count }, old: x[i0..<i1].joined(), new: y[j0..<j1].joined(), after: rest.reduce(0) { $0 + $1.count }, lead: k.map { before[$0...].joined() } ?? "")
        }
        let much = out.reduce(0) { $0 + $1.old.count }
        guard out.count <= 12, much * 5 <= was.count * 3 || out.count == 1 && much < 24 && much < was.count else { return nil }
        return out
    }

    /// Words, spaces and signs separately.
    static func tokens(_ s: String) -> [String] {
        var out: [String] = [], kind = -1
        for c in s {
            let k = c.isLetter || c.isNumber ? 0 : c.isNewline ? 2 : c.isWhitespace ? 1 : 3
            if k == kind, k < 2 { out[out.count - 1].append(c) } else { out.append(String(c)); kind = k }
        }
        return out
    }
}
