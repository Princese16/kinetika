import Foundation

/// A place that has to be touched: an element of the list or an area in the picture (in thousandths) with a short label saying what it is.
public enum Aim: Equatable, Sendable {
    case element(Int)
    case place([Int], String)

    public func name(on s: ScreenState?) -> String {
        switch self {
        case .element(let i): (s?.element(i)).map { Text.collapse($0.name.isEmpty && !$0.secure ? $0.value : $0.name) } ?? ""
        case .place(_, let t): t
        }
    }
    func real(_ r: (Int) -> Int) -> Aim { if case .element(let i) = self { .element(r(i)) } else { self } }
    /// The same with one click: this decides whether it is dangerous.
    var pressed: Action { switch self { case .element(let i): .click(i); case .place(let b, let t): .tap(b, t) } }
}

public enum Press: String, Sendable { case double, right }

public enum Style: String, CaseIterable, Sendable {
    case bold, italic, underline
    public var chord: String { switch self { case .bold: "cmd+b"; case .italic: "cmd+i"; case .underline: "cmd+u" } }
    /// "bold+italic". nil: at least one of them does not exist.
    static func list(_ s: String) -> [Style]? {
        let all = s.split(whereSeparator: { "+, ".contains($0) }).map { Style(rawValue: $0.lowercased()) }
        guard !all.isEmpty, !all.contains(where: { $0 == nil }) else { return nil }
        return Style.allCases.filter { all.contains($0) }
    }
}

/// Which place in the text to select: "tomorrow at 6 pm", "tomorrow|2" (the second such place) or "*" (the whole text).
public struct Passage: Equatable, Sendable {
    public var words: String
    public var nth: Int?
    public var all: Bool { words == "*" }

    public init(_ s: String) {
        words = s.trimmingCharacters(in: .whitespacesAndNewlines); nth = nil
        if let i = words.lastIndex(of: "|"), let n = Int(words[words.index(after: i)...].trimmingCharacters(in: .whitespaces)), (1...99).contains(n) {
            nth = n; words = String(words[..<i]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// All places where this is written. A word inside another word does not count ("art" in "start").
    public func places(in text: String) -> [NSRange] {
        let t = text as NSString
        guard !words.isEmpty else { return [] }
        if all { return t.length > 0 ? [NSRange(location: 0, length: t.length)] : [] }
        func letter(_ i: Int) -> Bool { i >= 0 && i < t.length && Unicode.Scalar(t.character(at: i)).map(CharacterSet.alphanumerics.contains) ?? false }
        func find(_ o: NSString.CompareOptions) -> [NSRange] {
            var out: [NSRange] = [], from = 0
            while from < t.length {
                let r = t.range(of: words, options: o, range: NSRange(location: from, length: t.length - from))
                guard r.location != NSNotFound, r.length > 0 else { break }
                from = r.location + r.length
                if letter(r.location), letter(r.location - 1) { continue }
                if letter(from - 1), letter(from) { continue }
                out.append(r)
            }
            return out
        }
        let exact = find(.literal)
        return exact.isEmpty ? find([.caseInsensitive]) : exact
    }
}

extension Action {
    /// The places the mouse will touch.
    var spots: [Aim] { switch self { case .mouse(_, let s): [s]; case .drag(let a, let b): [a, b]; default: [] } }
}
