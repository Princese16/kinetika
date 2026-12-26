import CoreGraphics
import Foundation

/// What is underlined, circled or pointed to with an arrow. `outline`: a line exactly along the edge of a real thing.
public struct Mark: Equatable, Sendable {
    public enum Shape: String, Sendable, CaseIterable { case underline, circle, arrow, check, cross, highlight, outline }
    public var shape: Shape
    public var id: Int?
    /// The exact text as it is seen on the screen.
    public var text: String?
    /// The place in the last picture in thousandths: x0, y0, x1, y1.
    public var box: [Int]?
    /// The colour. nil: the usual one, green; a cross is red.
    public var tint: Tint?
    /// A short label next to it.
    public var note: String?
    public init(_ shape: Shape, id: Int? = nil, text: String? = nil, box: [Int]? = nil, tint: Tint? = nil, note: String? = nil) { self.shape = shape; self.id = id; self.text = text; self.box = box; self.tint = tint; self.note = note }

    /// "exact words || red || label": after the first "||" come the colour and/or the label.
    static func split(_ s: String?) -> (text: String?, tint: Tint?, note: String?) {
        let p = (s ?? "").components(separatedBy: "||").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var tint: Tint?, note: String?
        for x in p.dropFirst() where !x.isEmpty { if tint == nil, let t = Tint(rawValue: x.lowercased()) { tint = t } else if note == nil { note = Text.clip(Text.collapse(x), 60) } }
        return (p[0].isEmpty ? nil : p[0], tint, note)
    }
}

/// The words of the sentence in the texts of the screen, even if the sentence is divided into several parts (some of it in bold, for example).
public enum WordFinder {
    public struct Hit: Equatable, Sendable { public var piece: Int; public var range: NSRange }

    static func words(_ s: String) -> [(word: String, range: NSRange)] {
        let t = Tokens(s)
        return zip(t.folded, t.ranges).map { ($0, NSRange($1, in: s)) }
    }

    /// `skip`: how many equal places to skip. `loose`: allows one recognition mistake in a longer word.
    public static func find(_ text: String, in pieces: [String], skip: Int = 0, loose: Bool = false) -> [Hit] {
        let want = Tokens(text).folded
        guard !want.isEmpty else { return [] }
        let all = pieces.enumerated().flatMap { i, p in words(p).map { (piece: i, word: $0.word, range: $0.range) } }
        guard all.count >= want.count else { return [] }
        func same(_ a: String, _ b: String) -> Bool { a == b || (loose && b.count >= 4 && Text.distance(a, b, limit: 1) <= 1) }
        var left = skip, last: [Hit] = [], i = 0
        while i <= all.count - want.count {
            guard want.indices.allSatisfy({ same(all[i + $0].word, want[$0]) }) else { i += 1; continue }
            var hits = all[i..<i + want.count].map { Hit(piece: $0.piece, range: $0.range) }
            // The sign at the end of a sentence is underlined too if it was asked for.
            if let e = text.trimmingCharacters(in: .whitespaces).last, !e.isLetter, !e.isNumber, let h = hits.last {
                let s = pieces[h.piece] as NSString, end = h.range.location + h.range.length
                if end < s.length, s.substring(with: NSRange(location: end, length: 1)) == String(e) { hits[hits.count - 1].range.length += 1 }
            }
            last = hits
            if left == 0 { return hits }
            left -= 1
            i += want.count
        }
        return last
    }
}

public extension Mark {
    /// Neighbouring underlines are joined into one whole line instead of a dash for each word.
    static func joined(_ actions: [PlannedAction], on state: ScreenState) -> [PlannedAction] {
        let pieces = state.elements.filter { $0.kind == .text || $0.kind == .field }.map { $0.value.isEmpty ? $0.label : $0.value }
        var out: [PlannedAction] = []
        for a in actions {
            if case .mark(let m) = a.action, m.shape == .underline, let t = m.text, case .mark(var last)? = out.last?.action, last.shape == .underline, last.id == m.id, last.tint == m.tint, last.note == nil, m.note == nil, let l = last.text,
               !WordFinder.find(l + " " + t, in: pieces).isEmpty {
                last.text = l + " " + t
                last.box = nil
                out[out.count - 1].action = .mark(last)
            } else { out.append(a) }
        }
        return out
    }
}

public enum Lines {
    /// Joins the places of words into whole lines.
    public static func join(_ rects: [CGRect]) -> [CGRect] {
        var out: [CGRect] = []
        for r in rects where r.width > 0 && r.height > 0 {
            if let l = out.last, abs(l.midY - r.midY) < min(l.height, r.height) * 0.6, r.minX > l.minX - 2, r.minX - l.maxX < max(l.height, r.height) * 2.5 { out[out.count - 1] = l.union(r) } else { out.append(r) }
        }
        return out
    }
}
