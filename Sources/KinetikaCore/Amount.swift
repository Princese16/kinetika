import CoreGraphics
import Foundation

/// How far the content really moved. `pages`: in parts of the visible height, down is positive.
public struct Scrolled: Equatable, Sendable {
    public var pages: Double, note: String
    public init(pages: Double, note: String = "") { self.pages = pages; self.note = note }
}

/// How much to scroll: from the model ("down 0.2") and from the user's words ("down a little").
public enum Amount {
    static let usual = 0.75, little = 0.18, tiny = 0.07

    /// The model's text: a direction and, if needed, a part of the visible height.
    static func planned(_ text: String) -> (ScrollDirection, Double)? {
        let w = text.lowercased().split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init)
        guard let d = w.lazy.compactMap(ScrollDirection.init(rawValue:)).first else { return nil }
        for x in w {
            let percent = x.hasSuffix("%")
            if let n = Double(percent ? String(x.dropLast()) : x), n > 0 { return (d, min(5, max(0.01, percent || n > 5 ? n / 100 : n))) }
            if ["little", "bit", "slightly"].contains(x) { return (d, little) }
            if x == "half" { return (d, 0.5) }
        }
        return (d, usual)
    }

    private struct Said { var verb = false, way = 0.0, size: Double?, more = false, back = false, much = false, few = false }
    private static func read(_ words: [String]) -> Said? {
        var s = Said(), i = 0
        func has(_ w: String, _ stems: [String]) -> Bool { stems.contains { w.hasPrefix($0) } }
        while i < words.count {
            let w = words[i], next = i + 1 < words.count ? words[i + 1] : ""
            i += 1
            if w == "too", ["much", "far"].contains(next) { s.much = true; i += 1 }
            else if w == "too", next == "little" { s.few = true; i += 1 }
            else if w == "not", next == "enough" { s.few = true; i += 1 }
            else if ["put", "move"].contains(w), ["back", "it"].contains(next) { continue }
            else if has(w, ["scrol"]) { s.verb = true }
            else if ["down", "lower"].contains(w) { s.way = 1 }
            else if ["up", "higher"].contains(w) { s.way = -1 }
            else if has(w, ["slight"]) || ["bit", "little"].contains(w) { s.size = min(s.size ?? 1, little) }
            else if w == "tiny" || w == "very" && has(next, ["little", "slight"]) { s.size = tiny }
            else if w == "half" { s.size = 0.5 }
            else if let n = Double(w), n > 0, has(next, ["percent"]) || next == "%" { s.size = min(5, n / 100); i += 1 }
            else if let n = Double(w) ?? ["one": 1, "two": 2, "three": 3][w], n > 0, n <= 5, has(next, ["screen", "page"]) { s.size = n; i += 1 }
            else if ["more", "again", "further"].contains(w) { s.more = true }
            else if w == "back" { s.back = true }
            else if w == "less" { s.few = false; s.much = true }
            else if ["please", "the", "a", "it", "page", "screen", "list", "this", "just", "of", "and", "but", "by"].contains(w) { continue }
            else { return nil }
        }
        return s
    }

    /// "Scroll down a little". nil: something else is said too, so the model decides.
    static func said(_ words: [String]) -> Action? {
        guard words.count <= 9, let s = read(words), s.verb, !s.much, !s.few, !s.back, s.way != 0 || s.size != nil || words.count == 1 else { return nil }
        return .scroll(s.way < 0 ? .up : .down, pages: s.size ?? usual)
    }

    /// Right after scrolling: "a bit more", "too far", "a little higher". Returns the new shift, down is positive.
    public static func followUp(_ raw: String, last: Double) -> Double? {
        let w = Text.words(raw).filter { $0 != "no" }
        guard !w.isEmpty, w.count <= 6, abs(last) > 0.004, let s = read(w) else { return nil }
        let size = abs(last), way = last < 0 ? -1.0 : 1.0
        if s.much { return -way * max(0.04, size * (s.size == nil ? 0.5 : 0.25)) }
        if s.few { return way * max(0.05, size * 0.7) }
        if s.back { return -way * (s.size.map { min($0, size) } ?? size) }
        if s.way != 0 { return s.verb && s.size == nil && !s.more ? nil : s.way * (s.size ?? min(size, 0.4)) }
        guard s.more || s.size != nil else { return nil }
        return way * (s.size.map { min($0, max(size, 0.1)) } ?? size)
    }
    /// The same request in the words that Kinetika carries out at once.
    public static func phrase(_ pages: Double) -> String { L("scroll \(pages < 0 ? "up" : "down")") + " \(max(1, Int((abs(pages) * 100).rounded()))) " + L("percent") }

    /// How far to scroll so that all of `what` fits into the visible part. The smallest movement; room is left at the top for a sticky header.
    static public func fit(_ what: CGRect, in area: CGRect) -> CGFloat {
        let spare = area.height - what.height
        // It does not fit: show it from the start.
        guard spare > 0 else { return what.minY - area.minY }
        let top = min(84, spare / 2), bottom = min(20, spare / 2)
        if what.minY < area.minY + top { return what.minY - (area.minY + top) }
        if what.maxY > area.maxY - bottom { return what.maxY - (area.maxY - bottom) }
        return 0
    }

    /// Scrolls exactly: measures how far it really moved and corrects the rest. `moved`: the shift since the last measurement, nil if unknown.
    public static func go(_ want: CGFloat, isolation: isolated (any Actor)? = #isolation, scroll: (CGFloat, Bool) async -> Bool, moved: () async -> CGFloat?) async -> CGFloat? {
        var total: CGFloat = 0, gain: CGFloat = 1, again = false
        for _ in 0..<6 {
            let left = want - total
            if abs(left) <= max(5, abs(want) * 0.05) { break }
            let ask = (abs(left / gain) < 1 ? (left < 0 ? -1 : 1) : left / gain)
            guard await scroll(ask, again) else { return nil }
            guard let d = await moved() else { return nil }
            if abs(d) < 1 { if again { break }; again = true; continue }
            again = false
            gain = min(8, max(0.2, abs(d / ask)))
            total += d
        }
        return total
    }
}
